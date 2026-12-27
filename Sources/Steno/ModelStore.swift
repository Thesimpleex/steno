import AppKit
import CryptoKit
import UniformTypeIdentifiers

/// Ein Sprachmodell von Hugging Face: eine Datei (Whisper) oder ein Ordner mit mehreren (Parakeet).
struct SpeechModel: Identifiable, Equatable {
    struct Part: Equatable {
        let path: String
        let bytes: Int64
        let sha256: String  // laut Hugging Face zur festen Revision
    }

    /// Name der Datei oder des Ordners bei den Modellen – daran erkennt Steno das gewählte Modell wieder.
    let file: String
    let name: String
    let summary: String
    /// Repository und Revision, zu der die Prüfsummen gehören – ein späterer Austausch auf „main“ ändert nichts.
    let source: String
    let parts: [Part]
    let isFolder: Bool

    var id: String { file }
    var bytes: Int64 { parts.reduce(0) { $0 + $1.bytes } }
    /// So viel Platz muss frei sein. Von Parakeet legt macOS noch eine übersetzte Fassung an, etwa genauso groß.
    var space: Int64 { bytes * (isFolder ? 2 : 1) + 500_000_000 }
    var localURL: URL { Paths.models.appendingPathComponent(file) }
    func url(of part: Part) -> URL { URL(string: "https://huggingface.co/\(source)/\(part.path)")! }
}

enum ModelCatalog {
    static let all = [
        SpeechModel(file: "parakeet-tdt-0.6b-v3", name: "Parakeet v3", summary: L("Am schnellsten, auch bei langen Diktaten"),
                    source: "FluidInference/parakeet-tdt-0.6b-v3-coreml/resolve/7dd20fe6b1797d35f5e3307e8b1732d9a178edfe",
                    parts: parakeet, isFolder: true),
        whisper("ggml-large-v3-turbo.bin", "Whisper Large v3 Turbo", L("Sehr genau, am besten für Schweizerdeutsch"),
                1_624_555_275, "1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69"),
        whisper("ggml-large-v3-turbo-q5_0.bin", L("Whisper Large v3 Turbo (kompakt)"), L("Fast genauso gut, ein Drittel so groß"),
                574_041_195, "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"),
        whisper("ggml-large-v3.bin", "Whisper Large v3", L("Größer und deutlich langsamer"),
                3_095_033_483, "64d182b440b98d5203c4f9bd541544d84c605196c4f7b845dfa11fb23594d1e2"),
        whisper("ggml-small.bin", "Whisper Small", L("Klein, dafür ungenauer"),
                487_601_967, "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b"),
        whisper("ggml-base.bin", "Whisper Base", L("Sehr klein – eher zum Testen"),
                147_951_465, "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe"),
    ]
    static let browseURL = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/tree/main")!

    static func model(_ file: String) -> SpeechModel? { all.first { $0.file == file } }

    /// Schweizerdeutsch versteht Whisper deutlich besser.
    static func recommended(for language: SpeechLanguage = .current) -> SpeechModel { all[language == .swissGerman ? 1 : 0] }
    /// Falls der Download des empfohlenen nicht klappt.
    static let compact = all[2]

    private static func whisper(_ file: String, _ name: String, _ summary: String, _ bytes: Int64, _ sha256: String) -> SpeechModel {
        SpeechModel(file: file, name: name, summary: summary,
                    source: "ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1",
                    parts: [.init(path: file, bytes: bytes, sha256: sha256)], isFolder: false)
    }

    /// Nur, was `Parakeet` braucht. Der größte Teil kommt zuletzt.
    private static let parakeet: [SpeechModel.Part] = [
        .init(path: "Decoder.mlmodelc/analytics/coremldata.bin", bytes: 243,
              sha256: "4238c4e81ecd0dc94bd7dfbb60f7e2cc824107c1ffe0387b8607b72833dba350"),
        .init(path: "Encoder.mlmodelc/analytics/coremldata.bin", bytes: 243,
              sha256: "42e638870d73f26b332918a3496ce36793fbb413a81cbd3d16ba01328637a105"),
        .init(path: "JointDecisionv3.mlmodelc/analytics/coremldata.bin", bytes: 243,
              sha256: "26def4bf73dd56d29dee21c8ef97cb8969e62f6120ed1adc91e46828e2737b6c"),
        .init(path: "Preprocessor.mlmodelc/analytics/coremldata.bin", bytes: 243,
              sha256: "c9beeb989c8d66f8be11df59bc6df277ec76cee404f6865b46243835ef562f6d"),
        .init(path: "Encoder.mlmodelc/coremldata.bin", bytes: 485,
              sha256: "d48034a167a82e88fc3df64f60af963ab3983538271175b8319e7d5720a0fb86"),
        .init(path: "Preprocessor.mlmodelc/coremldata.bin", bytes: 486,
              sha256: "dbde3f2300842c1fd51ef3ff948a0bcffe65ffd2dca10707f2509f32c1d65b1d"),
        .init(path: "JointDecisionv3.mlmodelc/coremldata.bin", bytes: 521,
              sha256: "f5fc08b741400f0088492c9e839418b1e18522f19cba28d361dd030c5f398342"),
        .init(path: "Decoder.mlmodelc/coremldata.bin", bytes: 554,
              sha256: "18647af085d87bd8f3121c8a9b4d4564c1ede038dab63d295b4e745cf2d7fb99"),
        .init(path: "Preprocessor.mlmodelc/metadata.json", bytes: 2_841,
              sha256: "2a98699e22d279dd37fa1d238aeb1c6db1df0d6fad687775324157689d8f3acf"),
        .init(path: "Encoder.mlmodelc/metadata.json", bytes: 2_921,
              sha256: "da24da9cca943fb29d7fa8e376d57fca7cb3aa08ca51b956b0b0e56813f087e9"),
        .init(path: "Decoder.mlmodelc/metadata.json", bytes: 3_427,
              sha256: "a39e93cd8371b8ded92635c7804fcd0590f0d1dd9415c6d19a0484be073077d9"),
        .init(path: "JointDecisionv3.mlmodelc/metadata.json", bytes: 3_453,
              sha256: "d9307211b9a37e0f0ac260c7660b1571a3de25841035cfdf9b58fd40425f890f"),
        .init(path: "JointDecisionv3.mlmodelc/model.mil", bytes: 11_775,
              sha256: "be60732943389a047175111a83f8839f3eb39d4803adafa828a0871b2f39818d"),
        .init(path: "Decoder.mlmodelc/model.mil", bytes: 13_110,
              sha256: "ef2a0a281695398a62fde86ac269c68f73d5b578d7ed3b31f2ba91a2d1ea1f35"),
        .init(path: "Preprocessor.mlmodelc/model.mil", bytes: 28_181,
              sha256: "4b8518a956450fec57f06c2a21bdffc26973f7f1fa6842fb38fe917f896b6b93"),
        .init(path: "parakeet_v3_vocab.json", bytes: 151_122,
              sha256: "7ec60e05f1b24480736ec0eed40900f4626bce1fa9a60fd700ec7e2a59198735"),
        .init(path: "Preprocessor.mlmodelc/weights/weight.bin", bytes: 491_072,
              sha256: "129b76e3aeafa8afa3ea76d995b964b145fe83700d579f6ff42c4c38fa0968ea"),
        .init(path: "Encoder.mlmodelc/model.mil", bytes: 959_769,
              sha256: "ed7b19156ca29fa7dfd6891deb9fda4b0e8893f68597c985d135736546a43808"),
        .init(path: "JointDecisionv3.mlmodelc/weights/weight.bin", bytes: 12_642_764,
              sha256: "4e0e63d840032f7f07ddb1d64446051166281e5491bf22da8a945c41f6eedb3e"),
        .init(path: "Decoder.mlmodelc/weights/weight.bin", bytes: 23_604_992,
              sha256: "48adf0f0d47c406c8253d4f7fef967436a39da14f5a65e66d5a4b407be355d41"),
        .init(path: "Encoder.mlmodelc/weights/weight.bin", bytes: 445_187_200,
              sha256: "e2020f323703477a5b21d7c2d282c403e371afb5962e79877e3033e73ba6f421"),
    ]
}

/// Welche Modelle da sind, welches läuft, und das Laden neuer Modelle.
///
/// `chosen` (gespeichert) ändert sich erst, wenn ein Modell wirklich geladen werden konnte.
final class ModelStore: NSObject, ObservableObject, URLSessionDownloadDelegate {
    enum Download: Equatable {
        case idle
        case loading(SpeechModel, received: Int64)
        case checking(SpeechModel)
        case failed(SpeechModel, String)
    }

    @Published private(set) var installed: Set<String> = []
    @Published private(set) var download = Download.idle
    /// Name eines Katalog-Modells oder voller Pfad eines eigenen Modells – so, wie der Nutzer es gewählt hat. Bis dahin
    /// gilt die Empfehlung für die Diktiersprache.
    var selection: String { chosen ?? ModelCatalog.recommended().file }
    @Published private var chosen: String?
    /// Was gerade tatsächlich läuft (kann vorübergehend vom gewählten abweichen).
    @Published private(set) var active: String?
    @Published private(set) var problem: String?

    /// Lädt das Modell und meldet, ob es geklappt hat.
    var load: ((URL, @escaping (Bool) -> Void) -> Void)?

    private let folder: URL
    private let configuration: URLSessionConfiguration
    private let save: (String) -> Void

    private var session: URLSession?
    private var pending: String?  // wird nach dem Download benutzt
    private var activating = false
    private var resumedTask = false  // lief der aktuelle Download aus Fortsetzungsdaten?
    private var resumeData: [String: Data] = [:]
    private var attempts = 0
    private var retry: DispatchWorkItem?

    init(folder: URL = Paths.models, chosen: String? = Settings.model, configuration: URLSessionConfiguration = .default,
         save: @escaping (String) -> Void = { Settings.model = $0 }) {
        self.folder = folder
        self.configuration = configuration
        self.save = save
        self.chosen = chosen
        super.init()
        removeLeftovers()
        refresh()
    }

    #if DEBUG
    /// Für die Vorschaubilder: so tun, als liefe dieses Modell – ohne Download.
    func pretendActive(_ file: String) {
        installed = [file]
        active = file
    }
    #endif

    var hasAnyModel: Bool { !installed.isEmpty || customPath.map { FileManager.default.fileExists(atPath: $0) } == true }
    var customPath: String? { selection.hasPrefix("/") ? selection : nil }

    func name(of id: String) -> String {
        id.hasPrefix("/") ? URL(fileURLWithPath: id).lastPathComponent : ModelCatalog.model(id)?.name ?? id
    }

    /// Beim Start (oder im Assistenten): gewähltes Modell laden; fehlt es, ein vorhandenes – sonst herunterladen.
    func prepare() {
        guard active == nil, pending == nil, !activating else { return }
        if let path = customPath {
            if FileManager.default.fileExists(atPath: path) { return activate(URL(fileURLWithPath: path), id: path, remember: true) }
            problem = L("Eigenes Modell nicht gefunden: %@", URL(fileURLWithPath: path).lastPathComponent)
        } else if installed.contains(selection), let model = ModelCatalog.model(selection) {
            return activate(url(of: model), id: model.file, remember: true)
        }
        if let fallback = ModelCatalog.all.first(where: { installed.contains($0.file) }) {
            activate(url(of: fallback), id: fallback.file, remember: false)  // Wahl bleibt gespeichert
        } else if customPath == nil {
            start(ModelCatalog.model(selection) ?? ModelCatalog.recommended())
        }
    }

    func select(_ model: SpeechModel) {
        retry?.cancel()
        if installed.contains(model.file) {
            pending = nil  // ein laufender Download installiert nur noch, ohne die Wahl zu überschreiben
            activate(url(of: model), id: model.file, remember: true)
        } else {
            start(model)
        }
    }

    func chooseCustomFile() {
        let panel = NSOpenPanel()
        panel.title = L("Eigenes Whisper-Modell wählen")
        panel.message = L("Eine ggml-Datei von whisper.cpp, z. B. von Hugging Face.")
        panel.allowedContentTypes = [UTType(filenameExtension: "bin") ?? .data]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        pending = nil
        activate(url, id: url.path, remember: true)
    }

    func delete(_ model: SpeechModel) {
        guard active != model.file, !isBusy(with: model) else { return }
        try? FileManager.default.removeItem(at: url(of: model))
        refresh()
    }

    func cancelDownload() {
        retry?.cancel()
        session?.invalidateAndCancel()
        session = nil
        pending = nil
        resumeData.removeAll()
        if let model = current { try? FileManager.default.removeItem(at: staging(model)) }
        download = .idle
    }

    func retryNow() {
        guard case .failed(let model, _) = download else { return }
        attempts = 0
        start(model)
    }

    func isBusy(with model: SpeechModel) -> Bool {
        switch download {
        case .loading(let m, _), .checking(let m): return m == model
        default: return false
        }
    }

    var isDownloading: Bool {
        switch download {
        case .loading, .checking: return true
        default: return false
        }
    }

    private func activate(_ url: URL, id: String, remember: Bool) {
        activating = true
        load?(url) { [weak self] ok in
            guard let self else { return }
            self.activating = false
            if ok {
                self.active = id
                if remember {
                    self.problem = nil
                    self.chosen = id
                    save(id)
                }
            } else {
                self.problem = L("Diese Modelldatei lässt sich nicht laden.")
            }
        }
    }

    private func url(of model: SpeechModel) -> URL { folder.appendingPathComponent(model.file) }

    private func refresh() {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        installed = Set(files.filter { ModelCatalog.model($0) != nil })
    }

    /// Reste abgebrochener Downloads aufräumen.
    private func removeLeftovers() {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for file in files where file.hasSuffix(".teil") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        }
    }

    // MARK: Download

    /// Hier sammeln sich die Teile, bis alle da sind – jeder erst, wenn seine Prüfsumme stimmt. Dann zieht das Ganze um.
    private func staging(_ model: SpeechModel) -> URL { folder.appendingPathComponent(model.file + ".teil", isDirectory: true) }

    private func missing(_ model: SpeechModel) -> [SpeechModel.Part] {
        model.parts.filter { !FileManager.default.fileExists(atPath: staging(model).appendingPathComponent($0.path).path) }
    }

    private func start(_ model: SpeechModel) {
        retry?.cancel()
        session?.invalidateAndCancel()
        session = nil
        if pending != model.file { attempts = 0 }
        pending = model.file
        let free = (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? .max
        guard free > model.space else {
            download = .failed(model, L("Nicht genug Speicherplatz frei (%@ nötig).",
                                        ByteCountFormatter.string(fromByteCount: model.space, countStyle: .file)))
            return
        }
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        loadNextPart(of: model)
    }

    private func loadNextPart(of model: SpeechModel) {
        guard let part = missing(model).first else { return install(model) }
        download = .loading(model, received: finishedBytes(model))
        if let data = resumeData.removeValue(forKey: model.url(of: part).absoluteString) {
            resumedTask = true
            session?.downloadTask(withResumeData: data).resume()
        } else {
            resumedTask = false
            session?.downloadTask(with: model.url(of: part)).resume()
        }
    }

    private func finishedBytes(_ model: SpeechModel) -> Int64 {
        model.bytes - missing(model).reduce(0) { $0 + $1.bytes }
    }

    private func install(_ model: SpeechModel) {
        session?.finishTasksAndInvalidate()
        session = nil
        let whole = model.isFolder ? staging(model) : staging(model).appendingPathComponent(model.parts[0].path)
        do {
            try? FileManager.default.removeItem(at: url(of: model))
            try FileManager.default.moveItem(at: whole, to: url(of: model))
        } catch {
            return fail(model, error.localizedDescription)
        }
        try? FileManager.default.removeItem(at: staging(model))
        download = .idle
        refresh()
        if pending == model.file {
            pending = nil
            activate(url(of: model), id: model.file, remember: true)
        }
    }

    private func fail(_ model: SpeechModel, _ reason: String) {
        session?.invalidateAndCancel()
        session = nil
        download = .failed(model, reason)
    }

    private var current: SpeechModel? {
        switch download {
        case .loading(let m, _), .checking(let m), .failed(let m, _): return m
        case .idle: return nil
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard self.session === session, case .loading(let model, let received) = download else { return }
        let total = finishedBytes(model) + totalBytesWritten
        guard total - received > 4_000_000 || total == model.bytes else { return }
        download = .loading(model, received: total)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard self.session === session, let model = current, let part = missing(model).first else { return }
        guard (downloadTask.response as? HTTPURLResponse).map({ 200..<300 ~= $0.statusCode }) == true else {
            if resumedTask { return start(model) }  // Fortsetzen ging schief – einmal frisch beginnen
            return fail(model, L("Der Server hat die Datei nicht geliefert."))
        }
        // Die temporäre Datei verschwindet, sobald diese Methode endet – also sofort umziehen.
        let target = staging(model).appendingPathComponent(part.path), arrived = target.appendingPathExtension("neu")
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: arrived)
            try FileManager.default.moveItem(at: location, to: arrived)
        } catch {
            return fail(model, error.localizedDescription)
        }
        if missing(model).count == 1 { download = .checking(model) }
        DispatchQueue.global(qos: .utility).async {
            let size = (try? FileManager.default.attributesOfItem(atPath: arrived.path)[.size] as? Int64) ?? 0
            let intact = size == part.bytes && Self.sha256(of: arrived) == part.sha256
            DispatchQueue.main.async {
                guard self.session === session else { return }  // inzwischen abgebrochen
                guard intact, (try? FileManager.default.moveItem(at: arrived, to: target)) != nil else {
                    try? FileManager.default.removeItem(at: arrived)
                    return self.fail(model, size == part.bytes
                        ? L("Die Prüfsumme stimmt nicht – bitte Steno aktualisieren.")
                        : L("Die Datei ist unvollständig angekommen."))
                }
                self.loadNextPart(of: model)
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard self.session === session, let error = error as? URLError, error.code != .cancelled, let model = current else { return }
        if resumedTask, error.userInfo[NSURLSessionDownloadTaskResumeData] == nil {
            resumedTask = false
            return start(model)  // Fortsetzen ging schief – einmal frisch beginnen
        }
        if let data = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data, let part = missing(model).first {
            resumeData[model.url(of: part).absoluteString] = data
        }
        fail(model, error.localizedDescription)

        // Nur bei Netzproblemen neu versuchen (z. B. beim Autostart ohne WLAN) – höchstens dreimal.
        let network: Set<URLError.Code> = [.notConnectedToInternet, .networkConnectionLost, .timedOut,
                                            .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed]
        let delays: [Double] = [30, 120, 600]
        guard network.contains(error.code), attempts < delays.count else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, case .failed(let failed, _) = self.download, failed == model, self.pending == model.file else { return }
            self.start(model)
        }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delays[attempts], execute: work)
        attempts += 1
    }

    private static func sha256(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try? handle.read(upToCount: 8 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
