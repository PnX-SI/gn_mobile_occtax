import Foundation

// A pending write is durable before dispatch. A lost response must never trigger a blind replay.
struct Upload {
    let client: GeoNature
    let account: Account
    let storage: Storage
    let catalog: Catalog

    private func send(_ req: URLRequest, label: String, record: inout Record) async throws -> Data {
        record.transfer.pending = label
        try storage.save(record)
        do {
            let response = try await client.fetch(req)
            return response.0
        } catch let error as HTTPFailure where [400, 401, 403, 404, 405, 413, 415, 422].contains(error.code) {
            record.transfer.pending = nil
            try storage.save(record)
            throw error
        }
    }
    private func imageRequest(_ id: UUID, type: Int, table: Int) throws -> URLRequest {
        let boundary = UUID().uuidString
        var data = Data()
        let parts = [
            "id_nomenclature_media_type": String(type), "id_table_location": String(table), "author": account.name,
            "title_fr": "Photographie de dénombrement",
        ]
        for (key, value) in parts {
            data.append(
                Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n".utf8))
        }
        data.append(
            Data(
                "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(id).jpg\"\r\nContent-Type: image/jpeg\r\n\r\n"
                    .utf8))
        data.append(try Data(contentsOf: storage.photo(id)))
        data.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return try client.request("gn_commons/media", body: data, type: "multipart/form-data; boundary=" + boundary)
    }
    // Never infer success from the number of remote occurrences alone.
    func confirmOccurrence(_ record: Record) async throws -> Record {
        guard let id = record.transfer.remoteID, record.transfer.pending?.hasPrefix("Taxon ") == true,
            record.occurrences.indices.contains(record.transfer.sent)
        else { throw Failure("Vérifiez cette étape dans GeoNature.") }
        let read = try await client.json("occtax/OCCTAX/releve/\(id)")["releve"]
        let properties = read["properties"]
        let local = record.occurrences[record.transfer.sent]
        let matches = properties["t_occurrences_occtax"].array.filter { $0["cd_nom"].int == local.taxon.id }
        guard read["id"].int == id, properties["id_digitiser"].int == account.id,
            properties["id_dataset"].int == record.dataset,
            matches.count == 1, let remote = matches.first
        else {
            throw Failure("Occurrence non confirmée. Vérifiez le relevé dans GeoNature avant de réessayer.")
        }
        let counts = remote["cor_counting_occtax"].array
        let expected = try local.payload(record.transfer.media)
        guard counts.count == local.counts.count, remote["nom_cite"].text == local.taxon.name,
            remote["comment"].text == local.comment,
            remote["determiner"].text == local.determiner
        else { throw Failure("L’occurrence distante diffère de la saisie.") }
        for key in Occurrence.keys.values where expected[key] != .null {
            guard remote[key] == expected[key] else { throw Failure("Nomenclature distante différente.") }
        }
        for (row, count) in zip(counts, local.counts) {
            let actualIDs = row["medias"].array.compactMap { $0["id_media"].int }
            let wanted = count.photos.compactMap { record.transfer.media[$0]?["id_media"].int }
            guard row["count_min"].int == count.min, row["count_max"].int == count.max,
                wanted.count == count.photos.count, actualIDs.sorted() == wanted.sorted(),
                Count.keys.allSatisfy({ key, column in
                    count.values.codes[key] == nil || count.values.codes[key] == row[column].int
                }),
                count.values.additional.allSatisfy({ key, value in row["additional_fields"][key] == value })
            else {
                throw Failure("Dénombrements ou médias différents dans GeoNature.")
            }
        }
        guard local.values.additional.allSatisfy({ key, value in remote["additional_fields"][key] == value }) else {
            throw Failure("Champs additionnels différents.")
        }
        var confirmed = record
        confirmed.transfer.sent += 1
        confirmed.transfer.pending = nil
        return confirmed
    }
    func run(_ original: Record) async throws {
        var record = original
        guard record.ready, record.transfer.pending == nil, record.transfer.locked || record.valid(catalog) else {
            throw Failure("Vérifiez le relevé avant l’envoi.")
        }
        var tableID = 0, typeID = 0
        let photos = record.photos.filter { record.transfer.media[$0] == nil }
        if !photos.isEmpty {
            let table = try await client.json("gn_commons/get_id_table_location/pr_occtax.cor_counting_occtax")
            guard let t = table.int,
                let type = catalog.options("TYPE_MEDIA").first(where: { $0.name.folded.contains("photo") })
            else { throw Failure("Type de média photo ou table de destination absent.") }
            tableID = t
            typeID = type.id
            for id in photos where !FileManager.default.fileExists(atPath: storage.photo(id).path) {
                throw Failure("Photo introuvable.")
            }
        }
        if record.transfer.remoteID == nil {
            let body = try record.payload(catalog, user: account.id)
            let request = try client.request("occtax/OCCTAX/only/releve", body: JSONEncoder().encode(body))
            let response = try await send(request, label: "Création du relevé", record: &record)
            guard let id = try JSONDecoder().decode(JSON.self, from: response)["id"].int, id > 0 else {
                throw Failure("Identifiant du relevé absent.")
            }
            record.transfer.remoteID = id
            record.transfer.pending = nil
            try storage.save(record)
        }
        guard let remote = record.transfer.remoteID else { return }
        for id in photos {
            let request = try imageRequest(id, type: typeID, table: tableID)
            let response = try await send(request, label: "Photo \(id)", record: &record)
            let media = try JSONDecoder().decode(JSON.self, from: response)
            guard media["id_media"].int != nil else { throw Failure("Réponse média invalide.") }
            record.transfer.media[id] = media
            record.transfer.pending = nil
            try storage.save(record)
        }
        for item in record.occurrences.dropFirst(record.transfer.sent) {
            let body = try item.payload(record.transfer.media)
            let request = try client.request(
                "occtax/OCCTAX/releve/\(remote)/occurrence", body: JSONEncoder().encode(body))
            _ = try await send(request, label: "Taxon \(item.taxon.name)", record: &record)
            record.transfer.sent += 1
            record.transfer.pending = nil
            try storage.save(record)
        }
        try storage.remove(record)
    }
}
