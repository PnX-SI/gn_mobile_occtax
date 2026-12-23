import XCTest
@testable import Occtax

// All scenarios run without DNS or a real GeoNature account.
private final class Stub: URLProtocol {
    static let lock = NSLock()
    static var requests: [String] = []
    static var failure: Int?
    static var rejection = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let path = url.path
        var body = "{}", status = 200
        if request.httpMethod == "GET", path.hasSuffix("/gn_commons/t_mobile_apps") {
            Self.lock.withLock { Self.requests.append(url.query ?? "unfiltered") }
            if path.hasPrefix("/legacy/") {
                body = url.query == nil
                    ? #"[{"app_code":"OCCTAX2","package":"fr.geonature.occtax2","settings":{"sync":{"gn_application_id":3}}}]"#
                    : "[]"
            } else if url.query == "app_code=OCCTAX" {
                body = #"[{"app_code":"OCCTAX","package":"fr.geonature.occtax2","settings":{"sync":{"gn_application_id":1}}}]"#
            } else {
                status = 500
            }
        } else if request.httpMethod == "GET", path.hasSuffix("/releve/123") {
            body =
                #"{"releve":{"id":123,"properties":{"id_dataset":12,"id_digitiser":42,"t_occurrences_occtax":[{"cd_nom":9,"nom_cite":"B","cor_counting_occtax":[{"count_min":1,"count_max":1}]}]}}}"#
        } else if path.contains("get_id_table_location") {
            body = "12"
        } else {
            let fail = Self.lock.withLock {
                Self.requests.append(path)
                return Self.requests.count == Self.failure
            }
            if fail {
                if Self.rejection {
                    status = 422
                } else {
                    client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                    return
                }
            }
            if path.hasSuffix("/only/releve") { body = #"{"id":123}"# }
            if path.hasSuffix("/media") { body = #"{"id_media":456,"unique_id_media":"sample"}"# }
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class SyncTests: XCTestCase {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    func scenario(fail: Int?, reject: Bool = false) throws -> (Upload, Record) {
        Stub.lock.withLock {
            Stub.requests = []
            Stub.failure = fail
            Stub.rejection = reject
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        let user = Account(
            server: URL(string: "https://example.invalid/geonature")!, id: 42, name: "Test", login: "demo")
        let db = try Storage(user, root: root)
        let api = GeoNature(server: user.server, session: URLSession(configuration: config))
        var catalog = Catalog()
        catalog.nomenclatures["TYPE_MEDIA"] = [Choice(id: 13, name: "Photo")]
        let photo = try db.savePhoto(Data([1, 2, 3]))
        var r = Record(position: Position(latitude: 45, longitude: 6), dataset: 12, observers: [42])
        r.occurrences = [
            Occurrence(taxon: Taxon(id: 7, name: "A"), counts: [Count(photos: [photo])]),
            Occurrence(taxon: Taxon(id: 9, name: "B"), counts: [Count()]),
        ]
        r.ready = true
        try db.save(r)
        return (Upload(client: api, account: user, storage: db, catalog: catalog), r)
    }
    func testSettingsAvoidBrokenApplicationList() async throws {
        let (upload, _) = try scenario(fail: nil)
        let settings = try await upload.client.settings()
        XCTAssertEqual(settings["sync"]["gn_application_id"].int, 1)
        XCTAssertEqual(Stub.requests, ["app_code=OCCTAX"])
    }

    func testSettingsFindAlternateAppCodeByPackage() async throws {
        let (upload, _) = try scenario(fail: nil)
        let client = GeoNature(server: try GeoNature.validate("https://example.invalid/legacy"),
                               session: upload.client.session)
        let settings = try await client.settings()
        XCTAssertEqual(settings["sync"]["gn_application_id"].int, 3)
        XCTAssertEqual(Stub.requests, ["app_code=OCCTAX", "unfiltered"])
    }

    func testFourUncertainWritesRemainLocked() async throws {
        for stage in 1...4 {
            let (upload, original) = try scenario(fail: stage)
            do {
                try await upload.run(original)
                XCTFail("Expected a network failure")
            } catch is URLError {}
            let reopened = try Storage(upload.account, root: root)
            let saved = try XCTUnwrap(reopened.list("record-%", as: Record.self).first)
            XCTAssertNotNil(saved.transfer.pending)
            XCTAssertEqual(saved.transfer.sent, stage == 4 ? 1 : 0)
            XCTAssertEqual(saved.transfer.remoteID, stage == 1 ? nil : 123)
            XCTAssertTrue(FileManager.default.fileExists(atPath: reopened.photo(original.photos[0]).path))
            do {
                try await upload.run(saved)
                XCTFail("Unexpected automatic retry")
            } catch is Failure {}
            XCTAssertEqual(Stub.requests.count, stage)
            try reopened.remove(saved)
        }
    }
    func testResumeAfterExplicitRejection() async throws {
        let (upload, original) = try scenario(fail: 4, reject: true)
        do {
            try await upload.run(original)
            XCTFail("Expected HTTP 422")
        } catch let error as HTTPFailure { XCTAssertEqual(error.code, 422) }
        let saved = try XCTUnwrap(upload.storage.list("record-%", as: Record.self).first)
        XCTAssertNil(saved.transfer.pending)
        XCTAssertEqual(saved.transfer.sent, 1)
        XCTAssertEqual(saved.transfer.media.count, 1)
        try await upload.run(saved)
        XCTAssertEqual(
            Stub.requests.map { String($0.split(separator: "/").last!) },
            ["releve", "media", "occurrence", "occurrence", "occurrence"])
        XCTAssertTrue(try upload.storage.list("record-%", as: Record.self).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: upload.storage.photo(original.photos[0]).path))
    }
    func testVerifyLostResponseWithoutResending() async throws {
        let (upload, original) = try scenario(fail: 4)
        do {
            try await upload.run(original)
            XCTFail("Expected lost response")
        } catch is URLError {}
        let db = upload.storage
        let saved = try XCTUnwrap(db.list("record-%", as: Record.self).first)
        var mismatch = saved
        mismatch.occurrences[1].counts[0].max = 7
        do {
            _ = try await upload.confirmOccurrence(mismatch)
            XCTFail("Unexpected confirmation")
        } catch is Failure {}
        let confirmed = try await upload.confirmOccurrence(saved)
        try db.save(confirmed)
        try await upload.run(confirmed)
        XCTAssertEqual(Stub.requests.count, 4)
        XCTAssertTrue(try db.list("record-%", as: Record.self).isEmpty)
    }
    func testTaxonIndex() throws {
        let (upload, _) = try scenario(fail: nil)
        let index = try TaxonIndex(upload.storage.directory.appending(path: "index.sqlite"), create: true)
        try index.append([
            Taxon(id: 1, name: "Lynx lynx", common: "Lynx boréal", lists: [100]),
            Taxon(id: 2, name: "Canis lupus", lists: [10]),
        ])
        try index.finish()
        let search = try index.search(TaxonFilter(query: "(lyn* OR canis) NOT lupus", list: 100), areas: [:], limit: 1)
        XCTAssertEqual(search.0.first?.id, 1)
        XCTAssertEqual(try index.search(TaxonFilter(query: "boreal", list: 10), areas: [:], limit: 50).1, 0)
        XCTAssertEqual(try index.search(TaxonFilter(query: "", list: -1), areas: [:], limit: 1).1, 2)
    }
}
