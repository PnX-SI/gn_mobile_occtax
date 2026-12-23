import Foundation

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

// Preserve types in server-defined fields, including booleans and numeric choices.
enum JSON: Codable, Equatable, Hashable {
    case object([String: JSON]), list([JSON]), string(String), number(Double), bool(Bool), null
    init(from decoder: Decoder) throws {
        let v = try decoder.singleValueContainer()
        if v.decodeNil() {
            self = .null
        } else if let s = try? v.decode(String.self) {
            self = .string(s)
        } else if let n = try? v.decode(Double.self) {
            self = .number(n)
        } else if let b = try? v.decode(Bool.self) {
            self = .bool(b)
        } else if let a = try? v.decode([JSON].self) {
            self = .list(a)
        } else {
            self = .object(try v.decode([String: JSON].self))
        }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .list(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
    static func id(_ n: Int) -> JSON { .number(Double(n)) }
    subscript(_ key: String) -> JSON {
        if case let .object(o) = self { return o[key] ?? .null }
        return .null
    }
    var array: [JSON] {
        if case let .list(a) = self { return a }
        return []
    }
    var text: String {
        switch self {
        case .string(let s): return s
        case .number(let n): return Int(exactly: n).map(String.init) ?? String(n)
        case .bool(let b): return b ? "true" : "false"
        case .list(let a): return a.map(\.text).joined(separator: ", ")
        default: return ""
        }
    }
    var int: Int? { Int(text) }
    var double: Double? { Double(text) }
    var yes: Bool { self == .bool(true) || text == "1" || text == "true" }
}

struct Account: Codable, Equatable {
    let server: URL
    let id: Int
    let name: String
    let login: String
    var scope: String { server.absoluteString + "#" + String(id) }
}

struct Choice: Identifiable, Codable, Hashable {
    let id: Int
    let name: String
    var detail = ""
    var taxonList: Int?
    var ranks: [Rank] = []
}
struct Rank: Codable, Hashable {
    var kingdom: String
    var group: String
    func allows(_ t: Taxon) -> Bool {
        (kingdom.isEmpty || kingdom == "any" || kingdom == t.kingdom)
            && (group.isEmpty || group == "any" || group == t.group)
    }
}
struct Taxon: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    var common = ""
    var full = ""
    var kingdom = ""
    var group = ""
    var lists: [Int] = []
    var index: String { "\(name) \(common) \(full) \(id)".folded }
}
extension String {
    var folded: String {
        folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
    }
}
struct Field: Identifiable, Codable, Equatable {
    let id: String
    let label: String
    let widget: String
    let required: Bool
    let targets: [String]
    let datasets: [Int]
    let choices: [JSON]
    let initial: JSON
    let nomenclature: String
    init(_ j: JSON) {
        id = j["field_name"].text
        label = j["field_label"].text
        widget = j["multiselect"].yes ? "multiselect" : j["type_widget"]["widget_name"].text
        required = j["required"].yes
        targets = j["objects"].array.map { $0["code_object"].text }
        datasets = j["datasets"].array.compactMap { $0["id_dataset"].int ?? $0.int }
        choices = j["field_values"].array
        initial = j["default_value"]
        nomenclature = j["code_nomenclature_type"].text
    }
}
struct ObservationArea: Codable, Hashable {
    var color: String
    var count: Int
    var date: String
}
struct Catalog: Codable {
    var settings: JSON = .null
    var users: [Choice] = []
    var datasets: [Choice] = []
    var indexName: String?
    var taxrefVersion: JSON?
    var syncInterval: TimeInterval {
        let duration = settings["sync"]["sync_periodicity_data"].text
        let scale: [Character: Double] = ["d": 86400, "h": 3600, "m": 60, "s": 1]
        guard let suffix = duration.last, let unit = scale[suffix], let value = Double(duration.dropLast()), value > 0
        else { return 7 * 86400 }
        return max(900, value * unit)
    }
    var ranks: Set<Rank> = []
    var taxonCount = 0
    var nomenclatures: [String: [Choice]] = [:]
    var labels: [String: String] = [:]
    var defaults: [String: Int] = [:]
    var fields: [Field] = []
    var areas: [Int: [Int: ObservationArea]] = [:]
    var updated: Date?
    var map: JSON { settings["map"] }
    var hours: Bool { settings["input"]["date"]["enable_hours"].yes }
    var endDate: Bool { settings["input"]["date"]["enable_end_date"].yes }
    func options(_ key: String, for taxon: Taxon? = nil) -> [Choice] {
        let all = nomenclatures[key] ?? []
        guard let taxon else { return all }
        return all.filter { $0.ranks.isEmpty || $0.ranks.contains(where: { $0.allows(taxon) }) }
    }
    func additional(_ target: String, _ dataset: Int) -> [Field] {
        fields.filter { field in
            (field.datasets.isEmpty || field.datasets.contains(dataset))
                && field.targets.contains(where: {
                    $0.replacingOccurrences(of: "OCCURRENCE", with: "OCCURENCE") == "OCCTAX_" + target
                })
        }
    }
    func keys(_ section: String, advanced: Bool = true) -> [String] {
        let custom = settings["nomenclature"][section].array
        if !custom.isEmpty {
            return custom.compactMap { item in
                guard item["visible"] != .bool(false), advanced || item["default"] != .bool(false) else { return nil }
                return item["key"].text.isEmpty ? item.text : item["key"].text
            }
        }
        if section == "counting" { return ["STADE_VIE", "SEXE", "OBJ_DENBR", "TYP_DENBR"] }
        return ["METH_OBS", "ETA_BIO"]
            + (advanced
                ? [
                    "METH_DETERMIN", "determiner", "STATUT_BIO", "OCC_COMPORTEMENT", "NATURALITE", "PREUVE_EXIST",
                    "comment",
                ] : [])
    }
}
struct Preferences: Codable, Equatable {
    var dataset = 0
    var observers: [Int] = []
    var scale = true
    var compass = true
    var zoom = true
    var layer = ""
    var useLayers = true
    var vector = ""
}
struct Position: Codable, Equatable {
    var latitude: Double
    var longitude: Double
    var area: Int?
    var valid: Bool { (-90...90).contains(latitude) && (-180...180).contains(longitude) }
}
struct Values: Codable, Equatable {
    var codes: [String: Int] = [:]
    var additional: [String: JSON] = [:]
    mutating func apply(_ fields: [Field]) {
        additional = additional.filter { pair in fields.contains { $0.id == pair.key } }
        for field in fields where additional[field.id] == nil && field.initial != .null {
            additional[field.id] = field.initial
        }
    }
    func valid(_ fields: [Field]) -> Bool {
        fields.allSatisfy { field in
            let v = additional[field.id] ?? .null
            return !field.required || !v.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
    func payload(_ keys: [String: String]) -> [String: JSON] {
        var body: [String: JSON] = ["additional_fields": .object(additional)]
        for (code, id) in codes { if let key = keys[code] { body[key] = .id(id) } }
        return body
    }
}

struct Count: Identifiable, Codable, Equatable {
    var id = UUID()
    var values = Values()
    var min = 1
    var max = 1
    var photos: [UUID] = []
    static let keys = [
        "OBJ_DENBR": "id_nomenclature_obj_count", "SEXE": "id_nomenclature_sex",
        "STADE_VIE": "id_nomenclature_life_stage", "TYP_DENBR": "id_nomenclature_type_count",
    ]
    func payload(_ media: [UUID: JSON]) throws -> JSON {
        var body = values.payload(Self.keys)
        body["count_min"] = .id(min)
        body["count_max"] = .id(max)
        if !photos.isEmpty {
            body["medias"] = .list(
                try photos.map {
                    guard let uploaded = media[$0] else { throw Failure("Photo non transférée.") }
                    return uploaded
                })
        }
        return .object(body)
    }
}
struct Occurrence: Identifiable, Codable, Equatable {
    var id = UUID()
    let taxon: Taxon
    var values = Values()
    var determiner = ""
    var comment = ""
    var counts: [Count] = []
    static let keys = [
        "ETA_BIO": "id_nomenclature_bio_condition", "METH_DETERMIN": "id_nomenclature_determination_method",
        "METH_OBS": "id_nomenclature_obs_technique", "NATURALITE": "id_nomenclature_naturalness",
        "OCC_COMPORTEMENT": "id_nomenclature_behaviour", "PREUVE_EXIST": "id_nomenclature_exist_proof",
        "STATUT_BIO": "id_nomenclature_bio_status", "STATUT_OBS": "id_nomenclature_observation_status",
    ]
    func payload(_ media: [UUID: JSON]) throws -> JSON {
        var body = values.payload(Self.keys)
        body["cd_nom"] = .id(taxon.id)
        body["nom_cite"] = .string(taxon.name)
        if !comment.isEmpty { body["comment"] = .string(comment) }
        if !determiner.isEmpty { body["determiner"] = .string(determiner) }
        body["cor_counting_occtax"] = .list(try counts.map { try $0.payload(media) })
        return .object(body)
    }
}
struct Transfer: Codable, Equatable {
    var remoteID: Int?
    var media: [UUID: JSON] = [:]
    var sent = 0
    var pending: String?
    var locked: Bool { pending != nil || remoteID != nil }
}
struct Record: Identifiable, Codable, Equatable {
    var id = UUID()
    var position: Position?
    var start = Date()
    var end = Date()
    var dataset = 0
    var observers: [Int] = []
    var values = Values()
    var comment = ""
    var occurrences: [Occurrence] = []
    var ready = false
    var transfer = Transfer()
    var photos: [UUID] { occurrences.flatMap { $0.counts.flatMap(\.photos) } }
    func validHeader(_ catalog: Catalog) -> Bool {
        position?.valid == true && dataset > 0 && !observers.isEmpty && (!catalog.endDate || end >= start)
            && values.valid(catalog.additional("RELEVE", dataset))
    }
    func valid(_ catalog: Catalog) -> Bool {
        validHeader(catalog) && !occurrences.isEmpty
            && occurrences.allSatisfy { occ in
                occ.values.valid(catalog.additional("OCCURENCE", dataset)) && !occ.counts.isEmpty
                    && occ.counts.allSatisfy {
                        $0.min >= 0 && $0.max >= $0.min && $0.values.valid(catalog.additional("DENOMBREMENT", dataset))
                    }
            }
    }
    func payload(_ catalog: Catalog, user: Int) throws -> JSON {
        guard let p = position, p.valid else { throw Failure("Pointage manquant.") }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.dateFormat = "yyyy-MM-dd"
        var body = values.payload(["TYP_GRP": "id_nomenclature_grp_typ"])
        let last = catalog.endDate ? end : start
        body["date_min"] = .string(fmt.string(from: start))
        body["date_max"] = .string(fmt.string(from: last))
        fmt.dateFormat = "HH:mm"
        body["hour_min"] = catalog.hours ? .string(fmt.string(from: start)) : .null
        body["hour_max"] = catalog.hours ? .string(fmt.string(from: last)) : .null
        body["id_digitiser"] = .id(user)
        body["id_dataset"] = .id(dataset)
        body["meta_device_entry"] = .string("mobile")
        body["observers"] = .list(observers.map(JSON.id))
        if !comment.isEmpty { body["comment"] = .string(comment) }
        return .object([
            "geometry": .object([
                "type": .string("Point"), "coordinates": .list([.number(p.longitude), .number(p.latitude)]),
            ]), "properties": .object(body),
        ])
    }
}
