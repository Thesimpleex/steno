import Foundation

/// Das Glätten im Diktat: Einstellung, Ziel-App und die Originale. Nur auf dem Hauptthread benutzen.
final class DictationPolish: @unchecked Sendable {
    static let shared = DictationPolish(model: TextModels.shared)

    private let model: (any TextModel)?
    private let isOn: () -> Bool
    /// Was zuletzt geglättet wurde. Nur im Speicher – so ist das Original auch ohne Verlauf noch da.
    private var originals: [(text: String, original: String)] = []
    /// Noch nicht abgeliefert, in der Reihenfolge des Sprechens: Ein kurzes Diktat darf ein langes nicht überholen.
    private var jobs: [Job] = []

    private final class Job: @unchecked Sendable {
        let text: String
        let spoken: String?
        let cancellation: Cancellation?
        let done: (String) -> Void
        var result: String?
        var task: Task<Void, Never>?

        init(_ text: String, spoken: String?, _ cancellation: Cancellation?, _ done: @escaping (String) -> Void) {
            self.text = text
            self.spoken = spoken
            self.cancellation = cancellation
            self.done = done
        }
    }

    init(model: (any TextModel)?, isOn: @escaping () -> Bool = { Settings.polish }) {
        self.model = model
        self.isOn = isOn
    }

    /// Beim Beginn der Aufnahme: Bis der Text da ist, ist das Modell geladen.
    func prepare(app: String?) {
        guard isOn(), let model = model as? LocalTextModel else { return }
        let instruction = PolishPrompt.instruction(PolishStyle(app: app), language: SpeechLanguage.current.whisperCode)
        DispatchQueue.global(qos: .userInitiated).async { model.prepare(instruction: instruction) }
    }

    /// `asIs`: Der Text soll so bleiben, sich aber trotzdem hinten anstellen. `spoken`: der Wortlaut, wenn ein Diktierbefehl schon
    /// etwas gestrichen hat. `cancellation`: Der Text wird nicht mehr gebraucht, das Modell soll frei sein. `done` kommt dann mit dem Text, wie er war.
    func run(_ text: String, app: String?, language: String, asIs: Bool = false, spoken: String? = nil, cancellation: Cancellation?, done: @escaping (String) -> Void) {
        for job in jobs where job.cancellation?.isCancelled == true { finish(job, job.text) }
        guard cancellation?.isCancelled != true else { return done(text) }
        let job = Job(text, spoken: spoken, cancellation, done)
        jobs.append(job)
        guard isOn(), !asIs, !text.isEmpty else { return finish(job, text) }
        let model = model
        job.task = Task.detached(priority: .userInitiated) {
            let result = await TextPolish.polish(text, style: PolishStyle(app: app), language: language, model: model)
            DispatchQueue.main.async { self.finish(job, result.text) }
        }
    }

    private func finish(_ job: Job, _ text: String) {
        guard job.result == nil else { return }
        job.result = text
        job.task?.cancel()
        while let first = jobs.first, let text = first.result {
            jobs.removeFirst()
            // Derselbe Wortlaut kann vorher aus einem anderen Diktat entstanden sein: Dann gilt dessen Original hier nicht mehr.
            if text == first.text { originals.removeAll { $0.text == text } } else { remember(text, original: first.text) }
            first.done(text)
        }
    }

    /// Steno wird beendet: Was noch beim Glätten ist, kommt nirgends mehr an.
    func abandon() -> [(text: String, spoken: String?)] {
        defer { jobs = [] }
        jobs.forEach { $0.task?.cancel() }
        return jobs.filter { $0.cancellation?.isCancelled != true && !($0.text.isEmpty && $0.spoken == nil) }.map { ($0.text, $0.spoken) }
    }

    private func remember(_ text: String, original: String) {
        originals.removeAll { $0.text == text }
        originals.append((text, original))
        if originals.count > 10 { originals.removeFirst() }
    }

    /// Wie es gesagt wurde, falls dieser Text geglättet ist.
    func original(of text: String) -> String? { originals.last { $0.text == text }?.original }

    /// Verlauf gelöscht: Dann soll auch hier nichts mehr liegen.
    func forget() { originals = [] }
}

extension PolishStyle {
    private static let mailApps: Set<String> = ["com.apple.mail", "com.microsoft.Outlook"]
    private static let chatApps: Set<String> = [
        "com.apple.MobileSMS", "com.tinyspeck.slackmacgap", "com.microsoft.teams2", "com.microsoft.teams", "net.whatsapp.WhatsApp", "desktop.WhatsApp",
        "ru.keepcoder.Telegram", "org.telegram.desktop", "com.tdesktop.Telegram", "org.whispersystems.signal-desktop", "com.hnc.Discord",
        "com.facebook.archon", "ch.threema.threema-web-desktop", "im.riot.app", "com.google.Chat", "us.zoom.xos",
    ]

    init(app: String?) {
        self = app.map { Self.mailApps.contains($0) ? .mail : Self.chatApps.contains($0) ? .chat : .plain } ?? .plain
    }
}
