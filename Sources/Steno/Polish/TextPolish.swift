import Foundation
import NaturalLanguage

/// Glättet ein fertiges Diktat: Füllwörter, Versprecher und Doppelungen weg, Satzzeichen und Absätze richtig.
///
/// Zögerlaute und Stottern fallen sofort weg, ohne Sprachmodell. Nur wenn danach noch etwas zu tun sein könnte, macht das Modell
/// einen Vorschlag, und `PolishMerge` übernimmt davon, was den Inhalt nicht ändern kann. Kommt der Vorschlag nicht
/// rechtzeitig, geht es ohne ihn weiter.
enum TextPolish {
    struct Result: Equatable {
        var text: String
        /// Warum nichts geglättet wurde. Nur für die Messung.
        var skipped: Skip?
    }

    enum Skip: String { case clean, tooLong, notReady, timeout, failed, unrelated }

    /// `limit`: Sekunden, die das Glätten höchstens dauern darf; ohne Angabe nach der Länge des Texts.
    static func polish(_ original: String, style: PolishStyle, language: String, model: (any TextModel)?,
                       limit: TimeInterval? = nil) async -> Result {
        let language = Self.language(of: original, setting: language)
        guard style == .mail else {
            return await rework(PolishMerge.tidy(original, language: language), style: style, language: language, model: model, limit: limit)
        }
        // Anrede und Gruß stehen fest; das Modell sieht nur, was dazwischen steht. Die Anrede zuerst: In „Liebe Frau Petersen, äh, vielen
        // Dank“ gehört das Komma ihr und nicht dem Zögern.
        let opened = MailForm(original, language: language, closing: false)
        var mail = MailForm(PolishMerge.tidy(opened.body, language: language), language: language, greeting: opened.greeting.isEmpty)
        if !opened.greeting.isEmpty { mail.greeting = PolishMerge.tidy(opened.greeting, language: language) }
        let result = await rework(mail.body, style: style, language: language, model: model, limit: limit)
        // Ohne Satzzeichen zeigt sich erst jetzt, wo die Anrede endet.
        let rest = MailForm(result.text, language: language, greeting: mail.greeting.isEmpty, closing: mail.closing.isEmpty)
        mail.greeting += rest.greeting
        mail.closing += rest.closing
        mail.body = rest.body
        return Result(text: mail.text, skipped: result.skipped)
    }

    /// Gefragt wird nur zu den Sätzen, in denen etwas zu tun sein könnte: Das Modell schreibt etwa 40 Wörter in der Sekunde, ein langes
    /// Diktat ganz abschreiben zu lassen würde vier Sekunden dauern.
    private static func rework(_ text: String, style: PolishStyle, language: String, model: (any TextModel)?, limit: TimeInterval?) async -> Result {
        var parts = PolishParts(text, language: language, style: style)
        let paragraphs = style != .chat && parts.wantsParagraphs
        guard paragraphs || parts.sections.contains(where: \.needsModel) else { return Result(text: text, skipped: .clean) }
        guard let model, model.isReady else { return Result(text: text, skipped: .notReady) }

        let asked = parts.sections.filter(\.needsModel).reduce(0) { $0 + $1.words }
        let deadline = Date.now.addingTimeInterval(limit ?? (paragraphs ? longest : timeLimit(words: asked)))
        var skipped: Skip?
        for i in parts.sections.indices where parts.sections[i].needsModel {
            let section = parts.sections[i].text
            if let limited = model as? LocalTextModel, 2_500 + section.count * 2 > limited.characterLimit { skipped = .tooLong; continue }
            switch await first(within: deadline.timeIntervalSinceNow, {
                try await model.rewrite(PolishPrompt.text(section, language: language), instruction: PolishPrompt.instruction(style, language: language))
            }) {
            case nil: skipped = .timeout
            case .failure: skipped = .failed
            case .success(let reply):
                let merged = PolishPrompt.candidates(in: reply).lazy.compactMap { PolishMerge.merge(section, $0, language: language, style: style) }.first
                if let merged { parts.sections[i].text = merged } else { skipped = .unrelated }
            }
        }
        if paragraphs, let question = parts.numbered,
           case .success(let reply) = await first(within: deadline.timeIntervalSinceNow, { try await model.rewrite(question, instruction: PolishPrompt.paragraphs) }) {
            parts.breakParagraphs(reply)
        }
        return Result(text: parts.text, skipped: skipped)
    }

    /// Ein Satz ist in gut einer halben Sekunde fertig; länger als vier Sekunden wartet niemand gern auf seinen Text.
    static func timeLimit(words: Int) -> TimeInterval { min(longest, 1.5 + Double(words) * 0.025) }
    private static let longest: TimeInterval = 4

    /// Die Sprache des Texts – wer Deutsch eingestellt hat, diktiert trotzdem manchmal eine englische Mail.
    static func language(of text: String, setting: String) -> String {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = SpeechLanguage.detectable.map { NLLanguage($0) }
        recognizer.processString(text)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value > 0.8 || setting == "auto" else {
            return setting == "auto" ? "de" : setting
        }
        return best.key.rawValue
    }

    /// Das Ergebnis, wenn es rechtzeitig kommt, sonst nil. Gewartet wird nicht auf das Modell: Ob und wann es einen Abbruch
    /// bemerkt, liegt nicht in Stenos Hand.
    static func first(within seconds: TimeInterval, _ work: @escaping @Sendable () async throws -> String) async -> Swift.Result<String, Error>? {
        guard seconds > 0 else { return nil }
        let once = Once()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.wait(continuation, for: Task.detached(priority: .userInitiated) {
                    do { once.resume(.success(try await work())) } catch { once.resume(.failure(error)) }
                })
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + seconds) { once.stop() }
            }
        } onCancel: {
            once.stop()
        }
    }

    /// Das erste Ergebnis zählt: die Antwort, die Zeitgrenze oder der Abbruch, in welcher Reihenfolge sie auch kommen.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Swift.Result<String, Error>?, Never>?
        private var task: Task<Void, Never>?
        private var isDone = false
        private var value: Swift.Result<String, Error>?

        func wait(_ continuation: CheckedContinuation<Swift.Result<String, Error>?, Never>, for task: Task<Void, Never>) {
            let isLate = lock.withLock {
                if !isDone { (self.continuation, self.task) = (continuation, task) }
                return isDone
            }
            if isLate {
                task.cancel()
                continuation.resume(returning: value)
            }
        }

        func resume(_ value: Swift.Result<String, Error>?) {
            let waiting = lock.withLock {
                guard !isDone else { return nil as CheckedContinuation<Swift.Result<String, Error>?, Never>? }
                isDone = true
                self.value = value
                defer { continuation = nil }
                return continuation
            }
            waiting?.resume(returning: value)
        }

        func stop() {
            resume(nil)
            lock.withLock { task }?.cancel()
        }
    }
}
