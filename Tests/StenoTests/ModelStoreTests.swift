import CryptoKit
import XCTest
@testable import Steno

/// Lädt erfundene Modelle von einem nachgestellten Server.
final class ModelStoreTests: XCTestCase {
    private var folder: URL!
    private var saved: [String] = []
    private var loaded: [URL] = []

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("modelle-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        FakeServer.reset()
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func store(chosen: String? = nil) -> ModelStore {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        let store = ModelStore(folder: folder, chosen: chosen, configuration: configuration) { [unowned self] in self.saved.append($0) }
        store.load = { [unowned self] url, done in
            self.loaded.append(url)
            done(FileManager.default.fileExists(atPath: url.path))
        }
        return store
    }

    private func model(_ name: String, _ contents: [(path: String, text: String)], isFolder: Bool) -> SpeechModel {
        SpeechModel(file: name, name: name, summary: "", source: "test/\(name)/resolve/1", parts: contents.map {
            FakeServer.files["/test/\(name)/resolve/1/\($0.path)"] = Data($0.text.utf8)
            let hash = SHA256.hash(data: Data($0.text.utf8)).map { String(format: "%02x", $0) }.joined()
            return .init(path: $0.path, bytes: Int64($0.text.utf8.count), sha256: hash)
        }, isFolder: isFolder)
    }

    private lazy var several = model("mehrere", [("a.json", "eins"), ("Encoder.mlmodelc/weights/weight.bin", "zwei zwei")], isFolder: true)

    private func content(_ path: String) -> String? { try? String(contentsOf: folder.appendingPathComponent(path), encoding: .utf8) }

    func testAModelOfSeveralFilesArrivesAsAFolder() {
        let store = store()
        store.select(several)
        waitFor { store.active == "mehrere" }
        XCTAssertEqual(content("mehrere/a.json"), "eins")
        XCTAssertEqual(content("mehrere/Encoder.mlmodelc/weights/weight.bin"), "zwei zwei")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["mehrere"], "nichts bleibt liegen")
        XCTAssertEqual(saved, ["mehrere"])
        XCTAssertEqual(store.selection, "mehrere")
        XCTAssertEqual(store.download, .idle)
    }

    func testASingleFileArrivesAsAFile() {
        let store = store()
        store.select(model("einzeln.bin", [("einzeln.bin", "ganz")], isFolder: false))
        waitFor { store.active == "einzeln.bin" }
        XCTAssertEqual(content("einzeln.bin"), "ganz")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["einzeln.bin"])
    }

    /// Kein Teil darf durchrutschen, der nicht genau der erwartete ist.
    func testAChangedFileIsRefused() {
        let store = store()
        let model = several
        FakeServer.files["/test/mehrere/resolve/1/Encoder.mlmodelc/weights/weight.bin"] = Data("zwei zwo!".utf8)
        store.select(model)
        waitFor { if case .failed = store.download { return true } else { return false } }
        XCTAssertNil(content("mehrere/a.json"))
        XCTAssertNil(store.active)
        XCTAssertTrue(loaded.isEmpty)
    }

    func testTryingAgainOnlyLoadsWhatIsMissing() {
        let store = store()
        let model = several, weight = "/test/mehrere/resolve/1/Encoder.mlmodelc/weights/weight.bin"
        let good = FakeServer.files[weight]
        FakeServer.files[weight] = nil
        store.select(model)
        waitFor { if case .failed = store.download { return true } else { return false } }
        FakeServer.files[weight] = good
        store.retryNow()
        waitFor { store.active == "mehrere" }
        XCTAssertEqual(FakeServer.requests.filter { $0.hasSuffix("a.json") }.count, 1)
    }

    func testCancellingLeavesNothingBehind() {
        let store = store()
        let model = several
        FakeServer.files["/test/mehrere/resolve/1/Encoder.mlmodelc/weights/weight.bin"] = nil
        store.select(model)
        waitFor { if case .failed = store.download { return true } else { return false } }
        store.cancelDownload()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        XCTAssertEqual(store.download, .idle)
    }

    /// Wer schon ein Modell gewählt hat, behält es – und lädt nichts herunter.
    func testAnUpdateKeepsTheChosenModel() throws {
        try Data("x".utf8).write(to: folder.appendingPathComponent("ggml-large-v3-turbo.bin"))
        let store = store(chosen: "ggml-large-v3-turbo.bin")
        store.prepare()
        XCTAssertEqual(store.active, "ggml-large-v3-turbo.bin")
        XCTAssertEqual(store.download, .idle)
        XCTAssertTrue(FakeServer.requests.isEmpty)
    }

    func testTheRecommendationFollowsTheLanguage() {
        XCTAssertEqual(ModelCatalog.recommended(for: .german).name, "Parakeet v3")
        XCTAssertEqual(ModelCatalog.recommended(for: .automatic).name, "Parakeet v3")
        XCTAssertEqual(ModelCatalog.recommended(for: .swissGerman).name, "Whisper Large v3 Turbo")
    }

    func testTheCatalogueIsComplete() {
        for model in ModelCatalog.all {
            XCTAssertEqual(Set(model.parts.map(\.path)).count, model.parts.count)
            for part in model.parts {
                XCTAssertEqual(part.sha256.count, 64)
                XCTAssertGreaterThan(part.bytes, 0)
                XCTAssertTrue(model.url(of: part).absoluteString.hasPrefix("https://huggingface.co/"))
                XCTAssertNotNil(model.source.range(of: "/resolve/[0-9a-f]{40}$", options: .regularExpression), "feste Revision")
            }
        }
        XCTAssertEqual(ModelCatalog.all.filter(\.isFolder).map(\.bytes), [483_105_645])
    }

    private func waitFor(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let deadline = Date.now.addingTimeInterval(10)
        while !condition(), Date.now < deadline { RunLoop.main.run(until: .now + 0.02) }
        XCTAssertTrue(condition(), file: file, line: line)
    }
}

private final class FakeServer: URLProtocol {
    private static let lock = NSLock()
    private static var _files: [String: Data] = [:], _requests: [String] = []
    static var files: [String: Data] {
        get { lock.withLock { _files } }
        set { lock.withLock { _files = newValue } }
    }
    static var requests: [String] { lock.withLock { _requests } }
    static func reset() { lock.withLock { (_files, _requests) = ([:], []) } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let data = Self.files[url.path]
        Self.lock.withLock { Self._requests.append(url.path) }
        let response = HTTPURLResponse(url: url, statusCode: data == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if let data { client?.urlProtocol(self, didLoad: data) }
        client?.urlProtocolDidFinishLoading(self)
    }
}
