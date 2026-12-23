import SwiftUI

@MainActor final class Workspace: ObservableObject {
    @Published var account: Account?
    @Published var catalog = Catalog()
    @Published var records: [Record] = []
    @Published var preferences = Preferences()
    @Published var busy = ""
    @Published var error: String?
    @Published var notice: String?
    @Published var needsLogin = false
    var sessionDefaults: [String: Int] = [:]
    private(set) var storage: Storage?
    private var client: GeoNature?
    private let defaults = UserDefaults.standard
    var lastServer: String { defaults.string(forKey: "server") ?? "" }
    var canEdit: Bool { busy.isEmpty && catalog.updated != nil }
    init() {
        #if DEBUG
            if let mode = ProcessInfo.processInfo.environment["OCCTAX_TEST"] {
                do { try fixture(reset: mode == "fresh") } catch { self.error = error.localizedDescription }
                return
            }
        #endif
        if let data = defaults.data(forKey: "account"), let user = try? JSONDecoder().decode(Account.self, from: data) {
            do { try open(user, cookie: SessionKey.cookie(for: user.scope)) } catch {
                self.error = error.localizedDescription
            }
        }
    }
    private func open(_ user: Account, cookie: String?) throws {
        let db = try Storage(user)
        let saved = try db.list("catalog", as: Catalog.self).first ?? Catalog()
        let prefs = try db.list("preferences", as: Preferences.self).first ?? Preferences()
        let local = try db.list("record-%", as: Record.self)
        db.cleanFiles(keeping: local, index: saved.indexName)
        account = user
        storage = db
        catalog = saved
        preferences = prefs
        records = local
        client = GeoNature(server: user.server, cookie: cookie)
        sessionDefaults = [:]
    }
    func connect(server: String, login: String, password: String) async {
        guard busy.isEmpty else { return }
        busy = "Connexion à GeoNature"
        do {
            let url = try GeoNature.validate(server)
            let api = GeoNature(server: url)
            let settings = try await api.settings()
            let (user, cookie) = try await api.login(login, password: password, settings: settings)
            try SessionKey.set(cookie, for: user.scope)
            try open(user, cookie: cookie)
            defaults.set(try JSONEncoder().encode(user), forKey: "account")
            defaults.set(url.absoluteString, forKey: "server")
            needsLogin = false
            busy = ""
            await refresh(settings: settings)
        } catch {
            busy = ""
            self.error = error.localizedDescription
        }
    }
    func logout() {
        guard busy.isEmpty, let account else { return }
        do { try SessionKey.set(nil, for: account.scope) } catch {
            self.error = error.localizedDescription
            return
        }
        defaults.removeObject(forKey: "account")
        self.account = nil
        catalog = Catalog()
        storage = nil
        records = []
        preferences = Preferences()
        client = nil
        notice = nil
        needsLogin = false
    }
    func refresh(settings: JSON? = nil, automatic: Bool = false) async {
        guard busy.isEmpty, let client, let storage, let account else { return }
        guard client.cookie != nil else {
            needsLogin = !automatic
            return
        }
        busy = "Configuration"
        defer { busy = "" }
        do {
            let config: JSON
            if let settings { config = settings } else { config = try await client.settings() }
            let next = try await client.catalog(
                settings: config, directory: storage.directory, cached: (automatic || settings != nil) ? catalog : nil
            ) { self.busy = $0 }
            busy = "Enregistrement des référentiels"
            try await Task.detached { try storage.put(next, key: "catalog") }.value
            var prefs = preferences
            if catalog.updated == nil {
                prefs.scale = next.map["show_scale"] != .bool(false)
                prefs.compass = next.map["show_compass"] != .bool(false)
                prefs.zoom = next.map["show_zoom"] != .bool(false)
            }
            if !next.datasets.contains(where: { $0.id == prefs.dataset }) {
                prefs.dataset = next.datasets.count == 1 ? next.datasets[0].id : 0
            }
            prefs.observers.removeAll { id in !next.users.contains { $0.id == id } }
            if prefs.observers.isEmpty, next.users.contains(where: { $0.id == account.id }) {
                prefs.observers = [account.id]
            }
            if let old = catalog.indexName, old != next.indexName {
                try? FileManager.default.removeItem(at: storage.directory.appending(path: old))
            }
            catalog = next
            setPreferences(prefs)
            notice = "Synchronisation terminée · \(next.taxonCount) taxons"
        } catch {
            if automatic {
                notice = "Mise à jour indisponible. Les données précédentes restent accessibles."
            } else {
                handle(error)
            }
        }
    }
    private func handle(_ error: Error) {
        if let http = error as? HTTPFailure, http.code == 401 {
            needsLogin = true
        } else {
            self.error = error.localizedDescription
        }
    }
    func setPreferences(_ prefs: Preferences) {
        do {
            try storage?.put(prefs, key: "preferences")
            preferences = prefs
        } catch { self.error = error.localizedDescription }
    }
    func values(_ keys: [String: String], taxon: Taxon?, fields: [Field]) -> Values {
        var v = Values()
        for key in keys.keys {
            let options = catalog.options(key, for: taxon)
            let candidate = [sessionDefaults[key], catalog.defaults[key]].compactMap { $0 }.first { id in
                options.contains { $0.id == id }
            }
            v.codes[key] = candidate ?? (options.count == 1 ? options[0].id : nil)
        }
        v.apply(fields)
        return v
    }
    func newRecord() -> Record {
        var item = Record(dataset: preferences.dataset, observers: preferences.observers)
        item.values = values(["TYP_GRP": ""], taxon: nil, fields: catalog.additional("RELEVE", item.dataset))
        return item
    }
    @discardableResult func save(_ item: Record) -> Bool {
        guard let storage else { return false }
        do {
            try storage.save(item)
            if let i = records.firstIndex(where: { $0.id == item.id }) {
                let deleted = Set(records[i].photos).subtracting(item.photos)
                records[i] = item
                for id in deleted { try? FileManager.default.removeItem(at: storage.photo(id)) }
            } else {
                records.insert(item, at: 0)
            }
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
    func remove(_ item: Record) {
        guard busy.isEmpty, !item.transfer.locked else { return }
        do {
            try storage?.remove(item)
            records.removeAll { $0.id == item.id }
        } catch { self.error = error.localizedDescription }
    }
    func confirm(_ item: Record) async throws {
        guard busy.isEmpty, let client, let storage, let account else { throw Failure("Session indisponible.") }
        busy = "Vérification de l’envoi"
        defer { busy = "" }
        let uploader = Upload(client: client, account: account, storage: storage, catalog: catalog)
        let result = try await uploader.confirmOccurrence(item)
        guard save(result) else { throw Failure("Enregistrement impossible.") }
        notice = "Occurrence confirmée. Relancez l’envoi pour terminer."
    }
    func upload() async {
        guard busy.isEmpty, let storage, let client, let account else { return }
        guard client.cookie != nil else {
            needsLogin = true
            return
        }
        let queue = records.filter { $0.ready && $0.transfer.pending == nil }
        guard !queue.isEmpty else { return }
        busy = "Envoi…"
        defer { busy = "" }
        let uploader = Upload(client: client, account: account, storage: storage, catalog: catalog)
        do {
            for (i, item) in queue.enumerated() {
                busy = "Envoi du relevé \(i+1) / \(queue.count)"
                try await uploader.run(item)
                records.removeAll { $0.id == item.id }
            }
            notice = "Envoi terminé"
        } catch { handle(error) }
        do { records = try storage.list("record-%", as: Record.self) } catch { self.error = error.localizedDescription }
    }
}
#if DEBUG
    extension Workspace {
        func fixture(reset: Bool) throws {
            let user = Account(
                server: URL(string: "https://example.invalid")!, id: 12, name: "Camille Martin", login: "test")
            let db = try Storage(user, root: URL.documentsDirectory.appending(path: "UITests"))
            if reset { for r in try db.list("record-%", as: Record.self) { try db.remove(r) } }
            var c = Catalog()
            c.users = [Choice(id: 12, name: "MARTIN Camille"), Choice(id: 14, name: "DUPONT Louise")]
            c.datasets = [Choice(id: 1, name: "Observations naturalistes", detail: "Suivi de la biodiversité")]
            let taxa = [
                Taxon(
                    id: 1, name: "Coccinella septempunctata", common: "Coccinelle à sept points",
                    full: "Coccinella septempunctata Linnaeus, 1758", kingdom: "Animalia", group: "Insectes"),
                Taxon(id: 2, name: "Lynx lynx", common: "Lynx boréal", kingdom: "Animalia", group: "Mammifères"),
            ]
            for (i, pair) in [
                ("METH_OBS", "Vu"), ("ETA_BIO", "Observé vivant"), ("STADE_VIE", "Adulte"), ("SEXE", "Non renseigné"),
                ("OBJ_DENBR", "Individu"), ("TYP_DENBR", "Ne sait pas"),
            ].enumerated() {
                c.nomenclatures[pair.0] = [Choice(id: i + 1, name: pair.1)]
                c.defaults[pair.0] = i + 1
            }
            let file = db.directory.appending(path: "test.sqlite")
            if !FileManager.default.fileExists(atPath: file.path) {
                let index = try TaxonIndex(file, create: true)
                try index.append(taxa)
                try index.finish()
            }
            c.indexName = file.lastPathComponent
            c.taxonCount = taxa.count
            c.ranks = Set(taxa.map { Rank(kingdom: $0.kingdom, group: $0.group) })
            c.updated = Date()
            catalog = c
            account = user
            storage = db
            records = try db.list("record-%", as: Record.self)
            preferences = Preferences(dataset: 1, observers: [12])
        }
    }
#endif
