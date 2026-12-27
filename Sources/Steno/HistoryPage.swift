import AppKit
import SwiftUI

struct HistoryPage: View {
    @ObservedObject var state: AppState
    let navigation: Navigation
    @ObservedObject private var store = HistoryStore.shared
    @State private var query = ""

    private var days: [(title: String, entries: [HistoryEntry])] {
        let query = query.trimmingCharacters(in: .whitespaces)
        let matches = query.isEmpty ? store.entries : store.entries.filter { $0.text.localizedCaseInsensitiveContains(query) }
        return Dictionary(grouping: matches) { Calendar.current.startOfDay(for: $0.date) }
            .sorted { $0.key > $1.key }
            .map { (Self.title(for: $0.key), $0.value) }
    }

    private var words: Int { store.entries.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count } }

    var body: some View {
        let days = self.days
        return PageScroll {
            PageHeader(title: L("Verlauf"),
                       subtitle: store.retentionDays == 0 ? L("Der Verlauf ist ausgeschaltet.")
                           : L("Einträge: %lld · Wörter: %@ · Aufbewahrung: %@", store.entries.count, words.formatted(),
                               retentionLabel(store.retentionDays))) {
                if !store.entries.isEmpty { SearchField(text: $query) }
            }

            if store.retentionDays == 0, store.entries.isEmpty {
                EmptyNote(title: L("Diktate werden nicht gespeichert.")) {
                    Button(L("Einstellungen öffnen")) { navigation.page = .settings }.buttonStyle(.pill)
                }
            } else if store.entries.isEmpty {
                EmptyNote(title: L("Noch keine Diktate."),
                          text: L("%@ halten, sprechen, loslassen. Danach steht der Text am Cursor und zum Nachlesen auch hier.",
                                  state.hotKey.symbol))
            } else if days.isEmpty {
                EmptyNote(title: L("Nichts gefunden.")) {
                    Button(L("Suche leeren")) { query = "" }.buttonStyle(.pill)
                }
            }

            ForEach(days, id: \.title) { day in
                TitledGroup(title: day.title) {
                    ForEach(Array(day.entries.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { RowDivider(inset: DictationRow<EmptyView>.textInset) }
                        HistoryRow(entry: entry)
                    }
                }
            }
        }
    }

    private static let dayFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return formatter
    }()

    private static func title(for day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return L("Heute") }
        if Calendar.current.isDateInYesterday(day) { return L("Gestern") }
        return dayFormat.string(from: day)
    }
}

/// Ein Diktat in Verlauf und Startseite: links wann, in der Mitte der Text, rechts „Kopieren“.
struct DictationRow<Content: View>: View {
    let time: String
    let copy: () -> Void
    /// Mit `delete` gibt es ein Kontextmenü zum Kopieren und Löschen.
    var delete: (() -> Void)?
    @ViewBuilder var content: Content
    @State private var hovering = false
    @State private var copied = false

    static var timeWidth: CGFloat { 60 }  // auch „12:43 PM“
    static var textInset: CGFloat { timeWidth + 12 }

    @ViewBuilder var body: some View {
        if let delete {
            row.contextMenu {
                Button(L("Kopieren")) { copyAndConfirm(copy, $copied) }
                Button(L("Löschen"), role: .destructive, action: delete)
            }
        } else {
            row
        }
    }

    private var row: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(time)
                .font(.time)
                .foregroundStyle(Theme.quiet)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: Self.timeWidth, alignment: .leading)
            content
                .font(.spoken)
                .foregroundStyle(Theme.ink)
                .lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading)
            CopyButton(copy: copy, copied: $copied).padding(.trailing, -6)
        }
        .padding(.vertical, 11)
        .rowHover(hovering)
        .onHover { hovering = $0 }
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry

    var body: some View {
        DictationRow(time: entry.date.formatted(date: .omitted, time: .shortened), copy: { TextInsertion.copy(entry.text) },
                     delete: { HistoryStore.shared.delete(entry) }) {
            PolishedText(entry: entry)
        }
    }
}

/// „1 Tag“, „7 Tage“, „30 Tage“ – ohne Pluralregeln im Code.
func retentionLabel(_ days: Int) -> String {
    switch days {
    case 0: return L("Nicht speichern")
    case 1: return L("1 Tag")
    case 30: return L("30 Tage")
    default: return L("7 Tage")
    }
}
