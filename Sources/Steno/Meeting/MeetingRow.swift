import SwiftUI

/// Wie Zeitpunkte und Meetings in Listen und Überschriften stehen: „Heute, 14:30 · 47 Min. · Anna Schmidt“.
enum MeetingFormat {
    private static let dayAndTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    private static let length: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .short
        formatter.allowedUnits = [.hour, .minute]
        formatter.zeroFormattingBehavior = .dropAll
        return formatter
    }()

    /// „Heute, 14:30“, „Gestern, 14:30“, sonst mit Datum.
    static func day(_ date: Date) -> String {
        let text = dayAndTime.string(from: date)
        return text.prefix(1).localizedUppercase + text.dropFirst()  // französisch sonst „aujourd’hui“ am Zeilenanfang
    }

    /// Leer unter einer Minute, sonst stünde dort „0 Min.“.
    static func duration(of info: MeetingInfo) -> String {
        info.duration >= 60 ? length.string(from: info.duration) ?? "" : ""
    }

    static func summary(of info: MeetingInfo) -> String {
        [day(info.startedAt), duration(of: info), info.participants]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

/// Zeigt, dass die Zeile weiterführt.
struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }
}

/// Zeile für ein Meeting: Titel, darunter Datum, Dauer und Teilnehmer – oder `detail`.
struct MeetingRow: View {
    let info: MeetingInfo
    var detail: String?
    /// `detail` nennt ein Problem.
    var warns = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(info.title).font(.rowTitle).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(detail ?? MeetingFormat.summary(of: info)).font(.time).foregroundStyle(warns ? Theme.accentText : Theme.quiet)
                        .lineLimit(detail == nil ? 1 : 3).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 12)
                Chevron()
            }
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .rowHover(hovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
