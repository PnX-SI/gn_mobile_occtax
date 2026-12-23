import MapKit
import SQLite3

struct Layer: Identifiable, Hashable {
    let name: String
    let source: String
    var id: String { source }
    var template: String {
        var url = source.replacingOccurrences(of: "{$", with: "{")
        if !url.contains("{z}") {
            if url.lowercased().contains("wmts") {
                url += "&TILEMATRIX={z}&TILEROW={y}&TILECOL={x}"
            } else {
                url = url.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/{z}/{x}/{y}.png"
            }
        }
        return url
    }
}
final class OfflineTiles: MKTileOverlay, @unchecked Sendable {
    private let db: OpaquePointer
    let xyz: Bool
    init(file: URL) throws {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
            let handle
        else {
            sqlite3_close(handle)
            throw Failure("Ouverture MBTiles impossible.")
        }
        guard
            sqlite3_exec(
                handle, "SELECT tile_data, tile_column, tile_row, zoom_level FROM tiles LIMIT 1", nil, nil, nil)
                == SQLITE_OK
        else {
            sqlite3_close(handle)
            throw Failure("Table MBTiles invalide.")
        }
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(handle, "SELECT value FROM metadata WHERE name='scheme'", -1, &stmt, nil)
        xyz =
            stmt != nil && sqlite3_step(stmt) == SQLITE_ROW
            && sqlite3_column_text(stmt, 0).map { String(cString: $0) } == "xyz"
        sqlite3_finalize(stmt)
        db = handle
        super.init(urlTemplate: nil)
        canReplaceMapContent = true
    }
    deinit { sqlite3_close(db) }
    func tile(x: Int, y: Int, z: Int) -> Data? {
        guard (0...30).contains(z) else { return nil }
        var stmt: OpaquePointer?
        guard
            sqlite3_prepare_v2(
                db, "SELECT tile_data FROM tiles WHERE zoom_level=? AND tile_column=? AND tile_row=?", -1, &stmt, nil)
                == SQLITE_OK
        else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, Int64(z))
        sqlite3_bind_int64(stmt, 2, Int64(x))
        sqlite3_bind_int64(stmt, 3, Int64(xyz ? y : (1 << z) - 1 - y))
        guard sqlite3_step(stmt) == SQLITE_ROW, let ptr = sqlite3_column_blob(stmt, 0) else { return nil }
        return Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, 0)))
    }
    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { result(self.tile(x: path.x, y: path.y, z: path.z), nil) }
    }
}
struct Zone {
    let id: Int?
    let polygon: MKPolygon
    func contains(_ point: CLLocationCoordinate2D) -> Bool {
        let p = MKMapPoint(point)
        func inside(_ ring: MKPolygon) -> Bool {
            guard ring.boundingMapRect.contains(p), ring.pointCount >= 3 else { return false }
            var last = ring.points()[ring.pointCount - 1], hit = false
            for i in 0..<ring.pointCount {
                let next = ring.points()[i]
                if (next.y > p.y) != (last.y > p.y),
                    p.x < (last.x - next.x) * (p.y - next.y) / (last.y - next.y) + next.x
                {
                    hit.toggle()
                }
                last = next
            }
            return hit
        }
        return inside(polygon) && !(polygon.interiorPolygons ?? []).contains(where: inside)
    }
    static func read(_ file: URL) throws -> [Zone] {
        let data = try Data(contentsOf: file)
        var zones: [Zone] = []
        if file.pathExtension.lowercased() == "wkt" {
            let text = String(decoding: data, as: UTF8.self)
            for line in text.split(whereSeparator: \.isNewline) {
                let parts = line.components(separatedBy: "(")
                let id = Int((parts.first ?? "").prefix(while: { $0.isNumber }))
                for part in parts.dropFirst() where !part.trimmingCharacters(in: .whitespaces).isEmpty {
                    let coords = part.prefix(while: { $0 != ")" }).split(separator: ",").compactMap {
                        pair -> CLLocationCoordinate2D? in
                        let xy = pair.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
                        guard xy.count >= 2 else { return nil }
                        return CLLocationCoordinate2D(latitude: xy[1], longitude: xy[0])
                    }
                    if coords.count >= 3 {
                        zones.append(Zone(id: id, polygon: MKPolygon(coordinates: coords, count: coords.count)))
                    }
                }
            }
        } else {
            for object in try MKGeoJSONDecoder().decode(data) {
                let feature = object as? MKGeoJSONFeature
                let props = feature?.properties.flatMap { try? JSONDecoder().decode(JSON.self, from: $0) }
                let id = props?["id_area"].int ?? props?["id"].int ?? feature?.identifier.flatMap(Int.init)
                let geometries: [Any] = feature?.geometry ?? [object]
                for geometry in geometries {
                    if let polygon = geometry as? MKPolygon { zones.append(Zone(id: id, polygon: polygon)) }
                    if let multi = geometry as? MKMultiPolygon {
                        zones += multi.polygons.map { Zone(id: id, polygon: $0) }
                    }
                }
            }
        }
        if zones.isEmpty { throw Failure("Aucun polygone reconnu.") }
        return zones
    }
}
extension Storage {
    var files: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []).filter {
            ["mbtiles", "geojson", "json", "wkt"].contains($0.pathExtension.lowercased())
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    var vectors: [String] { files.filter { $0.pathExtension.lowercased() != "mbtiles" }.map(\.lastPathComponent) }
    func layers(_ catalog: Catalog) -> [Layer] {
        var result = files.filter { $0.pathExtension.lowercased() == "mbtiles" }.map {
            Layer(name: $0.deletingPathExtension().lastPathComponent, source: $0.lastPathComponent)
        }
        for layer in catalog.map["layers"].array {
            let source = layer["source"].array.first?.text ?? layer["source"].text
            if source.hasPrefix("https://"), !result.contains(where: { $0.source == source }) {
                result.append(Layer(name: layer["label"].text, source: source))
            }
        }
        return result
    }
    func importLayer(_ url: URL) throws -> String {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.lowercased()
        guard ["mbtiles", "geojson", "json", "wkt"].contains(ext) else {
            throw Failure("Choisissez un fichier MBTiles, GeoJSON, JSON ou WKT.")
        }
        if ext == "mbtiles" { _ = try OfflineTiles(file: url) } else { _ = try Zone.read(url) }
        let target = directory.appending(path: url.lastPathComponent)
        let temp = directory.appending(path: UUID().uuidString)
        try FileManager.default.copyItem(at: url, to: temp)
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: temp)
        } else {
            try FileManager.default.moveItem(at: temp, to: target)
        }
        return target.lastPathComponent
    }
}
