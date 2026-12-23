import SQLite3
import Foundation

// Build one version per sync. Only publish the filename after all pages and indexes are committed.
final class TaxonIndex {
    let file: URL
    private let db: OpaquePointer
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    init(_ url: URL, create: Bool = false) throws {
        file = url
        var handle: OpaquePointer?
        let flags = create ? SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE : SQLITE_OPEN_READONLY
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw Failure("Référentiel TaxHub inaccessible.")
        }
        db = handle
        if create {
            try execute(
                "CREATE TABLE taxa (id INTEGER PRIMARY KEY, name TEXT, common TEXT, full TEXT, kingdom TEXT, subdivision TEXT, lists TEXT, terms TEXT)"
            )
        }
    }
    deinit { sqlite3_close(db) }
    private var error: Failure { Failure(String(cString: sqlite3_errmsg(db))) }
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error }
    }
    private func prepare(_ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw error }
        return stmt
    }
    func append(_ batch: [Taxon]) throws {
        let insert = try prepare("INSERT OR REPLACE INTO taxa VALUES (?,?,?,?,?,?,?,?)")
        defer { sqlite3_finalize(insert) }
        try execute("BEGIN")
        do {
            for t in batch {
                sqlite3_reset(insert)
                sqlite3_bind_int64(insert, 1, Int64(t.id))
                let ids = "," + t.lists.map(String.init).joined(separator: ",") + ","
                for (i, s) in [t.name, t.common, t.full, t.kingdom, t.group, ids, t.index].enumerated() {
                    guard sqlite3_bind_text(insert, Int32(i + 2), s, -1, transient) == SQLITE_OK else { throw error }
                }
                guard sqlite3_step(insert) == SQLITE_DONE else { throw error }
            }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
    func finish() throws {
        try execute(
            "CREATE INDEX scientific ON taxa (name,id); CREATE INDEX vernacular ON taxa (COALESCE(NULLIF(common,''),name),id);"
        )
    }
    func search(_ filter: TaxonFilter, areas: [Int: ObservationArea], limit: Int) throws -> ([Taxon], Int) {
        var tests = [String](), arguments = [String]()
        if let list = filter.list, list >= 0 {
            tests.append("instr(lists,?)>0")
            arguments.append(",\(list),")
        }
        if !filter.kingdom.isEmpty {
            tests.append("kingdom=?")
            arguments.append(filter.kingdom)
        }
        if !filter.group.isEmpty {
            tests.append("subdivision=?")
            arguments.append(filter.group)
        }
        if !filter.query.isEmpty { tests.append(TaxonQuery(filter.query).sql(&arguments)) }
        let predicate = tests.isEmpty ? "" : " WHERE " + tests.joined(separator: " AND ")
        let order = filter.common ? "COALESCE(NULLIF(common,''),name)" : "name"
        let stmt = try prepare(
            "SELECT id,name,common,full,kingdom,subdivision FROM taxa" + predicate + " ORDER BY " + order + ",id")
        defer { sqlite3_finalize(stmt) }
        for (i, v) in arguments.enumerated() {
            guard sqlite3_bind_text(stmt, Int32(i + 1), v, -1, transient) == SQLITE_OK else { throw error }
        }
        var result = [Taxon](), total = 0
        func text(_ i: Int32) -> String { String(cString: sqlite3_column_text(stmt, i)) }
        while true {
            try Task.checkCancellation()
            switch sqlite3_step(stmt) {
            case SQLITE_DONE: return (result, total)
            case SQLITE_ROW:
                let id = Int(sqlite3_column_int64(stmt, 0))
                if filter.observation != 0 && Taxa.period(areas[id], filter.days) != filter.observation { continue }
                total += 1
                if result.count < limit {
                    result.append(
                        Taxon(id: id, name: text(1), common: text(2), full: text(3), kingdom: text(4), group: text(5)))
                }
            default: throw error
            }
        }
    }
}
struct TaxonFilter: Equatable {
    let query: String
    var list: Int?
    var common = false
    var kingdom = ""
    var group = ""
    var observation = 0
    var days = 365
}
extension TaxonQuery {
    func sql(_ arguments: inout [String]) -> String {
        switch self {
        case .term(let value):
            let word = value.trimmingCharacters(in: CharacterSet(charactersIn: "*^"))
            if value.hasPrefix("^") {
                arguments.append(word)
                return "instr(terms,?)=1"
            }
            if value.hasSuffix("*") {
                arguments.append(" " + word)
                return "instr(' '||terms,?)>0"
            }
            arguments.append(word)
            return "instr(terms,?)>0"
        case .and(let a, let b): return "(" + a.sql(&arguments) + " AND " + b.sql(&arguments) + ")"
        case .or(let a, let b): return "(" + a.sql(&arguments) + " OR " + b.sql(&arguments) + ")"
        case .not(let a): return "(NOT " + a.sql(&arguments) + ")"
        }
    }
}
