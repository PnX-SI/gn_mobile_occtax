import XCTest
import SQLite3
@testable import Occtax

final class OfflineTests: XCTestCase {
    let account = Account(
        server: URL(string: "https://example.invalid/geonature")!, id: 42, name: "Martin", login: "test")
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }
    func testAccountsAndDrafts() throws {
        let db = try Storage(account, root: root)
        var record = Record()
        record.comment = "Été"
        try db.save(record)
        let another = Account(server: account.server, id: 17, name: "Martin", login: "user")
        XCTAssertTrue(try Storage(another, root: root).list("record-%", as: Record.self).isEmpty)
        let reopened = try Storage(account, root: root)
        XCTAssertEqual(try reopened.list("record-%", as: Record.self), [record])
        try db.remove(record)
        XCTAssertTrue(try reopened.list("record-%", as: Record.self).isEmpty)
    }
    func testTileScheme() throws {
        let db = try Storage(account, root: root)
        let file = db.directory.appending(path: "nantes.mbtiles")
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &handle), SQLITE_OK)
        XCTAssertEqual(
            sqlite3_exec(
                handle,
                "CREATE TABLE tiles(zoom_level,tile_column,tile_row,tile_data); INSERT INTO tiles VALUES (3,1,5,X'010203');",
                nil, nil, nil), SQLITE_OK)
        sqlite3_close(handle)
        let layer = try OfflineTiles(file: file)
        XCTAssertEqual(layer.tile(x: 1, y: 2, z: 3), Data([1, 2, 3]))
        XCTAssertNil(layer.tile(x: 1, y: 5, z: 3))
    }
    func testArea() throws {
        let db = try Storage(account, root: root)
        let file = db.directory.appending(path: "area.geojson")
        try Data(
            #"{"type":"Feature","properties":{"id_area":17},"geometry":{"type":"Polygon","coordinates":[[[1,45],[3,45],[3,47],[1,47],[1,45]]]}}"#
                .utf8
        ).write(to: file)
        let zones = try Zone.read(file)
        XCTAssertEqual(zones.first?.id, 17)
        XCTAssertTrue(zones[0].contains(.init(latitude: 46, longitude: 2)))
        XCTAssertFalse(zones[0].contains(.init(latitude: 47, longitude: 4)))
    }
    func testAdvancedSearch() {
        let lynx = Taxon(id: 2, name: "Lynx lynx", common: "Lynx boréal")
        XCTAssertTrue(TaxonQuery("(Ibex OR lyn*) NOT felis").matches(lynx.index))
        XCTAssertFalse(TaxonQuery("lynx AND felis").matches(lynx.index))
        XCTAssertTrue(TaxonQuery("lynx boreal").matches(lynx.index))
    }
    func testDynamicFields() throws {
        let field = Field(
            try JSONDecoder().decode(
                JSON.self,
                from: Data(
                    #"{"field_name":"test","required":true,"objects":[{"code_object":"OCCTAX_OCCURENCE"}],"datasets":[{"id_dataset":1}]}"#
                        .utf8)))
        var catalog = Catalog()
        catalog.fields = [field]
        XCTAssertEqual(catalog.additional("OCCURENCE", 1), [field])
        XCTAssertTrue(catalog.additional("OCCURENCE", 2).isEmpty)
        var v = Values()
        XCTAssertFalse(v.valid([field]))
        v.additional["test"] = .bool(false)
        XCTAssertTrue(v.valid([field]))
    }
    func testAPIContract() throws {
        var item = Record(position: Position(latitude: 47, longitude: -1, area: 13), dataset: 12, observers: [5, 9])
        item.values.codes = ["TYP_GRP": 133]
        let payload = try item.payload(Catalog(), user: 42)
        XCTAssertEqual(payload["geometry"]["coordinates"], .list([.number(-1), .number(47)]))
        XCTAssertEqual(payload["properties"]["id_digitiser"], .id(42))
        XCTAssertEqual(payload["properties"]["id_nomenclature_grp_typ"], .id(133))
        XCTAssertEqual(payload["properties"]["hour_min"], .null)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(payload), as: UTF8.self).contains("feature_id"))
        var occurrence = Occurrence(taxon: Taxon(id: 10, name: "Test"))
        occurrence.values.codes = ["METH_OBS": 41]
        occurrence.counts = [Count(min: 1, max: 4)]
        let body = try occurrence.payload([:])
        XCTAssertEqual(body["id_nomenclature_obs_technique"], .id(41))
        XCTAssertEqual(body["cor_counting_occtax"].array[0]["count_max"], .id(4))
    }
    func testSessionIsolation() throws {
        let api = GeoNature(server: account.server, cookie: "token=test")
        let foreign = try api.request("taxref", base: URL(string: "https://other.invalid"))
        XCTAssertNil(foreign.value(forHTTPHeaderField: "Cookie"))
        XCTAssertThrowsError(try GeoNature.validate("http://insecure.invalid"))
        XCTAssertEqual(try api.request("auth/login").url?.path, "/geonature/api/auth/login")
    }
}
