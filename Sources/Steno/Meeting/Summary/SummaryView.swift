import SwiftUI

/// Die Zusammenfassung über der Mitschrift. Ein Klick auf die Zeit führt zu der Stelle, auf die sich der Punkt stützt.
struct SummaryView: View {
    let summary: MeetingSummary
    let show: (TimeInterval) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if summary.isEmpty {
                Text(L("Keine Kernaussagen, Entscheidungen oder Aufgaben gefunden.")).font(.row).foregroundStyle(Theme.quiet)
            } else {
                section(L("Kernaussagen"), summary.keyPoints.map { ($0.offset, $0.text) })
                section(L("Entscheidungen"), summary.decisions.map { ($0.offset, $0.text) })
                section(L("Aufgaben aus dem Gespräch"), summary.tasks.map { ($0.offset, $0.line) })
                Footnote(L("Automatisch erstellt. Es gilt, was in der Mitschrift steht."))
            }
            if let note = summary.note { Footnote(note) }
        }
    }

    private var timeWidth: CGFloat {
        let last = (summary.keyPoints.map(\.offset) + summary.decisions.map(\.offset) + summary.tasks.map(\.offset)).max() ?? 0
        return last >= 3600 ? 58 : 46
    }

    @ViewBuilder private func section(_ title: String, _ items: [(offset: TimeInterval, text: String)]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                SectionTitle(title)
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Button(MeetingMarkdown.timestamp(item.offset)) { show(item.offset) }
                            .buttonStyle(.plain)
                            .font(.time)
                            .foregroundStyle(Theme.accentText)
                            .frame(width: timeWidth, alignment: .leading)
                            .help(L("Stelle in der Mitschrift zeigen"))
                        Text(item.text).font(.system(size: 13.5)).foregroundStyle(Theme.ink).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }
}

/// Was statt der Zusammenfassung dasteht, solange es keine gibt.
struct SummaryStatus: View {
    let status: MeetingSummaries.Status

    var body: some View {
        switch status {
        case .waiting: Text(L("Wird gleich zusammengefasst …")).font(.row).foregroundStyle(Theme.quiet)
        case .running(let fraction):
            HStack(spacing: 10) {
                ProgressView(value: fraction).frame(width: 120).accessibilityHidden(true)
                Text(L("Wird zusammengefasst …") + " " + fraction.formatted(.percent.precision(.fractionLength(0)))).font(.row.monospacedDigit()).foregroundStyle(Theme.quiet)
            }
        case .failed: Text(L("Die Zusammenfassung hat nicht geklappt.")).font(.row).foregroundStyle(Theme.quiet)
        }
    }
}

/// Der Schalter für die Einstellungen. Noch nicht eingebaut: Die Zusammenfassung ist nicht zuverlässig genug. Sobald sie es ist,
/// gehört er in `SettingsPage` unter „Meetings“.
struct SummaryToggle: View {
    @AppStorage(Settings.summariesKey) private var isOn = false

    var body: some View {
        Row(title: L("Meetings zusammenfassen"), detail: detail) {
            Toggle(L("Meetings zusammenfassen"), isOn: $isOn).toggleStyle(.ink).disabled(TextModels.shared == nil)
        }
    }

    private var detail: String {
        guard let model = TextModels.shared else { return L("Braucht Apple Intelligence (ab macOS 26).") }
        return model.isReady ? L("Kernaussagen, Entscheidungen und Aufgaben mit Zeitangabe über der Mitschrift. Nicht alles wird gefunden, einzelnes kann falsch sein.")
            : L("Dafür Apple Intelligence in den Systemeinstellungen einschalten.")
    }
}
