import Foundation

struct HTTPFailure: LocalizedError {
    let code: Int
    let path: String
    var errorDescription: String? {
        switch code {
        case 401, 403: return "Authentification ou droits insuffisants. Reconnectez-vous. (\(code))"
        default: return "Réponse HTTP \(code) pour \(path)."
        }
    }
}

private final class SameOriginRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let original = task.originalRequest, let from = original.url, let to = request.url,
            from.host == to.host, from.port == to.port, to.scheme == "https", to.user == nil, to.password == nil,
            original.httpMethod == "GET" || [307, 308].contains(response.statusCode)
        else {
            completionHandler(nil)
            return
        }
        var next = request
        next.setValue(original.value(forHTTPHeaderField: "Cookie"), forHTTPHeaderField: "Cookie")
        completionHandler(next)
    }
}

struct GeoNature {
    let server: URL
    var cookie: String?
    var session: URLSession = GeoNature.transport
    static let transport: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 60
        return URLSession(configuration: c, delegate: SameOriginRedirect(), delegateQueue: nil)
    }()
    static func validate(_ url: String) throws -> URL {
        let text = url.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(
            in: CharacterSet(charactersIn: "/"))
        guard let u = URL(string: text), u.scheme == "https", u.host != nil, u.user == nil, u.password == nil,
            u.query == nil, u.fragment == nil
        else { throw Failure("Renseignez l’URL HTTPS de GeoNature.") }
        return u
    }
    func request(
        _ path: String, base: URL? = nil, query: [String: String] = [:], body: Data? = nil,
        type: String = "application/json"
    ) throws -> URLRequest {
        let root = base ?? server
        guard var url = URLComponents(url: root.appending(path: "api/" + path), resolvingAgainstBaseURL: false) else {
            throw Failure("URL invalide.")
        }
        if !query.isEmpty { url.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let endpoint = url.url else { throw Failure("Adresse de service invalide.") }
        var req = URLRequest(url: endpoint)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if root.scheme == server.scheme && root.host == server.host && root.port == server.port {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        if let body {
            req.httpMethod = "POST"
            req.setValue(type, forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        return req
    }
    func fetch(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw Failure("Réponse GeoNature invalide.") }
        guard (200...299).contains(http.statusCode) else {
            throw HTTPFailure(code: http.statusCode, path: req.url?.path ?? "")
        }
        return (data, http)
    }
    func json(_ path: String, base: URL? = nil, query: [String: String] = [:], body: JSON? = nil) async throws -> JSON {
        let req = try request(path, base: base, query: query, body: try body.map { try JSONEncoder().encode($0) })
        let data = try await fetch(req).0
        do { return try JSONDecoder().decode(JSON.self, from: data) } catch {
            throw Failure("Format inattendu pour \(path).")
        }
    }
    func settings() async throws -> JSON {
        let endpoint = "gn_commons/t_mobile_apps"
        let package = "fr.geonature.occtax2"
        // GeoNature reads every matching settings file. An unrelated broken file can fail the entire list.
        var apps = try await json(endpoint, query: ["app_code": "OCCTAX"]).array
        if !apps.contains(where: { $0["package"].text == package }) {
            // Some installations register this package as OCCTAX2 or use a custom app code.
            apps = try await json(endpoint).array
        }
        guard
            let app = apps.first(where: { $0["package"].text == package })
                ?? apps.first(where: { $0["app_code"].text.hasPrefix("OCCTAX") })
        else { throw Failure("Occtax Mobile n’est pas configuré sur ce serveur.") }
        let config = app["settings"]
        if config["sync"] != .null { return config }
        let url = try Self.validate(app["url_settings"].text)
        guard url.host == server.host, url.port == server.port else { throw Failure("URL de configuration externe.") }
        let data = try await fetch(URLRequest(url: url)).0
        return try JSONDecoder().decode(JSON.self, from: data)
    }
    func login(_ login: String, password: String, settings: JSON) async throws -> (Account, String) {
        let sync = settings["sync"]
        let credentials = JSON.object([
            "id_application": .id(sync["gn_application_id"].int ?? sync["uh_application_id"].int ?? 1),
            "login": .string(login), "password": .string(password),
        ])
        let req = try request("auth/login", body: JSONEncoder().encode(credentials))
        let (data, response) = try await fetch(req)
        let user = try JSONDecoder().decode(JSON.self, from: data)["user"]
        let headers = response.allHeaderFields as? [String: String] ?? [:]
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headers, for: server)
        guard let id = user["id_role"].int ?? user["id"].int, id > 0,
            let value = HTTPCookie.requestHeaderFields(with: cookies)["Cookie"], !value.isEmpty
        else { throw Failure("Session GeoNature absente.") }
        let display = [user["nom_role"].text, user["prenom_role"].text].joined(separator: " ").trimmingCharacters(
            in: .whitespaces)
        return (Account(server: server, id: id, name: display.isEmpty ? login : display, login: login), value)
    }
    func catalog(
        settings: JSON, directory: URL, cached: Catalog? = nil, progress: @escaping @MainActor (String) -> Void
    ) async throws -> Catalog {
        var c = Catalog(settings: settings)
        let sync = settings["sync"]
        await progress("Jeux de données et observateurs")
        let datasets = try await json("meta/datasets", body: .object(["create": .string("OCCTAX")]))
        c.datasets = datasets.array.compactMap { d in
            guard let id = d["id_dataset"].int, d["active"] != .bool(false) else { return nil }
            return Choice(
                id: id, name: d["dataset_name"].text, detail: d["dataset_desc"].text, taxonList: d["id_taxa_list"].int)
        }
        let users = try await json("users/menu/\(sync["observers_list_id"].int ?? 1)")
        c.users = users.array.compactMap { u in
            guard let id = u["id_role"].int else { return nil }
            return Choice(id: id, name: u["nom_role"].text.uppercased() + " " + u["prenom_role"].text)
        }.sorted { $0.name < $1.name }
        guard !c.datasets.isEmpty, !c.users.isEmpty else {
            throw Failure("Aucun jeu de données ou observateur accessible. Vérifiez vos droits.")
        }
        await progress("Nomenclatures et champs additionnels")
        let types = try await json("nomenclatures/nomenclatures/taxonomy")
        let defaults = try await json("occtax/defaultNomenclatures")
        for group in types.array {
            let code = group["mnemonique"].text
            c.labels[code] = group["label_default"].text
            let choices: [Choice] = group["nomenclatures"].array.compactMap { item in
                guard let id = item["id_nomenclature"].int else { return nil }
                let ranks = item["taxref"].array.map { Rank(kingdom: $0["regne"].text, group: $0["group2_inpn"].text) }
                return Choice(
                    id: id, name: item["label_default"].text, detail: item["cd_nomenclature"].text, ranks: ranks)
            }
            c.nomenclatures[code] = choices
            if let id = defaults[code].int, choices.contains(where: { $0.id == id }) { c.defaults[code] = id }
        }
        guard !c.nomenclatures.isEmpty else { throw Failure("Nomenclatures manquantes.") }
        if settings["nomenclature"]["additional_fields"] != .bool(false) {
            let fields = try await json("gn_commons/additional_fields", query: ["module_code": "OCCTAX"])
            c.fields = fields.array.sorted { ($0["field_order"].int ?? 0) < ($1["field_order"].int ?? 0) }.map(
                Field.init)
        }
        let hub = try Self.validate(
            sync["taxhub_url"].text.isEmpty
                ? server.appending(path: "api/taxhub").absoluteString : sync["taxhub_url"].text)
        let limit = min(10000, max(1, sync["page_size"].int ?? 10000))
        let version = try? await json("taxref/version", base: hub)
        c.taxrefVersion = version
        var built: URL?
        var finished = false
        defer { if !finished, let built { try? FileManager.default.removeItem(at: built) } }
        var page = 1
        if let cached, let name = cached.indexName, let version, version["update_date"] != .null,
            cached.taxrefVersion == version, cached.settings["sync"]["taxhub_url"] == sync["taxhub_url"],
            FileManager.default.fileExists(atPath: directory.appending(path: name).path)
        {
            c.indexName = name
            c.ranks = cached.ranks
            c.taxonCount = cached.taxonCount
        } else {
            let index = try TaxonIndex(directory.appending(path: "taxa-" + UUID().uuidString + ".sqlite"), create: true)
            built = index.file
            c.indexName = index.file.lastPathComponent
            var seen = Set<Int>()
            while true {
                try Task.checkCancellation()
                await progress("Taxons · page \(page)")
                let query = ["fields": "listes", "orderby": "cd_nom", "page": String(page), "limit": String(limit)]
                var batch = [Taxon]()
                let result = try await json("taxref", base: hub, query: query)
                let items = result["items"].array
                let before = seen.count
                for t in items {
                    guard let id = t["cd_nom"].int, seen.insert(id).inserted else { continue }
                    c.ranks.insert(Rank(kingdom: t["regne"].text, group: t["group2_inpn"].text))
                    batch.append(
                        Taxon(
                            id: id, name: t["lb_nom"].text, common: t["nom_vern"].text, full: t["nom_complet"].text,
                            kingdom: t["regne"].text, group: t["group2_inpn"].text,
                            lists: t["listes"].array.compactMap(\.int)))
                }
                try index.append(batch)
                if let total = result["total"].int, seen.count >= total { break }
                if items.count < (result["limit"].int ?? limit) {
                    guard (result["total"].int ?? seen.count) <= seen.count else {
                        throw Failure("Pagination TaxHub incomplète.")
                    }
                    break
                }
                guard seen.count > before else { throw Failure("Pagination TaxHub incomplète.") }
                page += 1
            }
            guard !seen.isEmpty else { throw Failure("Aucun taxon fourni par TaxHub.") }
            c.taxonCount = seen.count
            try index.finish()
        }
        let area = sync["code_area_type"].text
        if !area.isEmpty {
            page = 1
            var previous: JSON?
            while true {
                try Task.checkCancellation()
                await progress("Observations par maille · page \(page)")
                let data = try await json(
                    "synthese/color_taxon",
                    query: ["orderby": "cd_nom", "code_area_type": area, "limit": String(limit), "page": String(page)])
                guard case .list(let rows) = data, rows.first != previous || rows.isEmpty else {
                    throw Failure("Pagination des mailles invalide.")
                }
                for row in rows {
                    guard let id = row["cd_nom"].int, let zone = row["id_area"].int else { continue }
                    c.areas[zone, default: [:]][id] = ObservationArea(
                        color: row["color"].text, count: row["nb_obs"].int ?? 0,
                        date: String(row["last_date"].text.prefix(10)))
                }
                if rows.count < limit { break }
                previous = rows.first
                page += 1
            }
        }
        finished = true
        c.updated = Date()
        return c
    }
}
