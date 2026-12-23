import Foundation
import Security
import SQLite3
import CryptoKit

enum SessionKey {
    static func query(_ scope: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Bundle.main.bundleIdentifier ?? "Occtax", kSecAttrAccount as String: scope,
        ]
    }
    static func set(_ cookie: String?, for scope: String) throws {
        let q = query(scope)
        guard let cookie else {
            let status = SecItemDelete(q as CFDictionary)
            if status != errSecSuccess && status != errSecItemNotFound {
                throw Failure("Suppression de la session impossible.")
            }
            return
        }
        let attrs =
            [
                kSecValueData as String: Data(cookie.utf8),
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            ] as [String: Any]
        var status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(q.merging(attrs) { _, b in b } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw Failure("Impossible d’enregistrer la session dans le trousseau.") }
    }
    static func cookie(for scope: String) -> String? {
        var q = query(scope)
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}

// A complete catalog replaces the previous snapshot in one atomic SQLite statement.
final class Storage {
    let directory: URL
    private let db: OpaquePointer
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    init(_ account: Account, root: URL = URL.applicationSupportDirectory) throws {
        let key = SHA256.hash(data: Data(account.scope.utf8)).map { String(format: "%02x", $0) }.joined()
        directory = root.appending(path: key, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(directory.appending(path: "observations.sqlite").path, &handle) == SQLITE_OK, let handle
        else {
            sqlite3_close(handle)
            throw Failure("Ouverture de la base impossible.")
        }
        db = handle
        guard
            sqlite3_exec(
                db, "CREATE TABLE IF NOT EXISTS entries (key TEXT PRIMARY KEY, value BLOB NOT NULL)", nil, nil, nil)
                == SQLITE_OK
        else { throw Failure("Création de la base impossible.") }
    }
    deinit { sqlite3_close(db) }
    private func statement(_ sql: String, _ key: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw error }
        guard sqlite3_bind_text(stmt, 1, key, -1, transient) == SQLITE_OK else {
            sqlite3_finalize(stmt)
            throw error
        }
        return stmt
    }
    private var error: Failure { Failure(String(cString: sqlite3_errmsg(db))) }
    func put<T: Encodable>(_ value: T, key: String) throws {
        let data = try JSONEncoder().encode(value)
        let stmt = try statement("INSERT OR REPLACE INTO entries VALUES (?,?)", key)
        defer { sqlite3_finalize(stmt) }
        let status = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 2, $0.baseAddress, Int32($0.count), transient) }
        guard status == SQLITE_OK, sqlite3_step(stmt) == SQLITE_DONE else { throw error }
    }
    func list<T: Decodable>(_ pattern: String, as type: T.Type) throws -> [T] {
        let stmt = try statement("SELECT value FROM entries WHERE key LIKE ? ORDER BY rowid DESC", pattern)
        defer { sqlite3_finalize(stmt) }
        var result: [T] = []
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW:
                let data = Data(bytes: sqlite3_column_blob(stmt, 0), count: Int(sqlite3_column_bytes(stmt, 0)))
                result.append(try JSONDecoder().decode(T.self, from: data))
            case SQLITE_DONE: return result
            default: throw error
            }
        }
    }
    func save(_ record: Record) throws { try put(record, key: "record-" + record.id.uuidString) }
    func remove(_ record: Record) throws {
        let stmt = try statement("DELETE FROM entries WHERE key=?", "record-" + record.id.uuidString)
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw error }
        for id in record.photos { try? FileManager.default.removeItem(at: photo(id)) }
    }
    // Only on reopening a workspace, when no form or import is editing these files.
    func cleanFiles(keeping records: [Record], index: String?) {
        let keep = Set(records.flatMap(\.photos))
        for url in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        {
            if url.pathExtension == "jpg", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                !keep.contains(id)
            {
                try? FileManager.default.removeItem(at: url)
            }
            if url.lastPathComponent.hasPrefix("taxa-"), url.pathExtension == "sqlite", url.lastPathComponent != index {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
    func photo(_ id: UUID) -> URL { directory.appending(path: id.uuidString + ".jpg") }
    func savePhoto(_ data: Data) throws -> UUID {
        let id = UUID()
        try data.write(to: photo(id), options: [.atomic, .completeFileProtection])
        return id
    }
}
