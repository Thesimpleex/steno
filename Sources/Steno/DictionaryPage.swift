import AppKit
import SwiftUI

struct DictionaryPage: View {
    @ObservedObject private var store = DictionaryStore.shared
    @State private var word = ""
    @State private var from = ""
    @State private var to = ""
    @State private var sample = ""
    @State private var corrected = ""

    var body: some View {
        PageScroll {
            PageHeader(title: L("Wörterbuch"), subtitle: L("Damit Namen und Begriffe immer richtig geschrieben werden."))

            TitledGroup(title: L("Deine Wörter")) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        InputField(placeholder: L("z. B. ein Name"), text: $word, onSubmit: addWord)
                        Button(L("Hinzufügen"), action: addWord)
                            .buttonStyle(.pill(.primary, large: true))
                            .disabled(!canAddWord)
                    }
                    if store.woerter.isEmpty {
                        Text(L("Noch keine Wörter.")).font(.row).foregroundStyle(Theme.quiet)
                    } else {
                        FlowLayout(spacing: 8) {
                            ForEach(store.woerter, id: \.self) { entry in
                                Chip(text: entry) { store.woerter.removeAll { $0 == entry } }
                            }
                        }
                    }
                    Footnote(L("Steno achtet beim Zuhören darauf und korrigiert ähnlich klingende Verhörer automatisch."))
                }
                .padding(.top, 14)
            }

            TitledGroup(title: L("Feste Ersetzungen")) {
                // Ein Raster, damit jede Ersetzung genau unter ihrem Feld steht.
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 0) {
                    GridRow {
                        InputField(placeholder: L("Steno schreibt …"), text: $from)
                        arrow
                        InputField(placeholder: L("… richtig ist"), text: $to, onSubmit: addReplacement)
                        Button(L("Hinzufügen"), action: addReplacement)
                            .buttonStyle(.pill(.primary, large: true))
                            .disabled(from.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(.vertical, 14)
                    ForEach(store.ersetzungen) { r in
                        RowDivider().gridCellColumns(4)
                        GridRow {
                            Text(r.von).font(.row).foregroundStyle(Theme.quiet).padding(.leading, 11)
                            arrow
                            Text(r.zu).font(.rowTitle).padding(.leading, 11)
                            IconButton(symbol: "xmark", name: L("%@ entfernen", r.von), size: 24) {
                                store.ersetzungen.removeAll { $0.id == r.id }
                            }
                            .gridColumnAlignment(.trailing)
                            .padding(.trailing, -6)
                        }
                        .padding(.vertical, 7)
                    }
                }
                if !store.ersetzungen.isEmpty { RowDivider() }
                Footnote(L("Werden immer exakt ersetzt – für Fälle, die der automatische Abgleich nicht erkennt."))
                    .padding(.top, store.ersetzungen.isEmpty ? 0 : 12)
            }

            TitledGroup(title: L("Korrektur testen")) {
                VStack(alignment: .leading, spacing: 12) {
                    InputField(placeholder: L("z. B. „Termin mit Frau Meyr“ – einen Satz mit falsch geschriebenem Namen"), text: $sample)
                    if !sample.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            arrow
                            Text(corrected).font(.spoken).foregroundStyle(Theme.ink).textSelection(.enabled)
                        }
                        .padding(.leading, 11)
                    }
                    Footnote(L("Prüft deine Einträge ohne Diktieren: Darunter steht der Satz so, wie Steno ihn nach dem Diktat einfügen würde."))
                }
                .padding(.top, 14)
                .onChange(of: sample, initial: true) { correctSample() }
                .onChange(of: store.woerter) { correctSample() }
                .onChange(of: store.ersetzungen.map { [$0.von, $0.zu] }) { correctSample() }
            }
        }
    }

    private var arrow: some View {
        Image(systemName: "arrow.right").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.quiet).accessibilityHidden(true)
    }

    /// Ein Wort, das schon in der Liste steht, lässt sich nicht noch einmal hinzufügen – der Knopf zeigt das gleich.
    private var canAddWord: Bool {
        let entry = word.trimmingCharacters(in: .whitespacesAndNewlines)
        return !entry.isEmpty && !store.woerter.contains(entry)
    }

    /// Auf der Queue der Nachbearbeitung: Die Rechtschreibprüfung verträgt keine gleichzeitigen Aufrufe, etwa während
    /// ein Meeting läuft, und wäre bei jedem Neuzeichnen auf dem Main-Thread zu langsam.
    private func correctSample() {
        let text = sample, vocabulary = store.vocabulary
        let language = SpeechLanguage.current
        TextCleanup.queue.async {
            let result = TextCleanup.apply(text, vocabulary, language: language.whisperCode, swiss: language == .swissGerman)
            DispatchQueue.main.async {
                if sample == text { corrected = result }  // ein späterer Satz ist schon unterwegs
            }
        }
    }

    private func addWord() {
        let entry = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canAddWord else { return }
        store.woerter.append(entry)
        word = ""
    }

    private func addReplacement() {
        let entry = from.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entry.isEmpty else { return }
        store.ersetzungen.append(Replacement(von: entry, zu: to.trimmingCharacters(in: .whitespacesAndNewlines)))
        from = ""
        to = ""
    }
}
