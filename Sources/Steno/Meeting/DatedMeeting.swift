import SwiftUI

/// Ein Meeting wie im Kalender: links groß der Tag, daneben Titel, Uhrzeit und Teilnehmer, rechts die Dauer.
struct DatedMeeting: View {
    let info: MeetingInfo
    let action: () -> Void
    @State private var hovering = false

    /// „Heute“, sonst „Dez“, bei älteren Jahren „Dez 2025“.
    private var month: String {
        if Calendar.current.isDateInToday(info.startedAt) { return L("Heute") }
        let thisYear = Calendar.current.isDate(info.startedAt, equalTo: .now, toGranularity: .year)
        return info.startedAt.formatted(thisYear ? .dateTime.month(.abbreviated) : .dateTime.month(.abbreviated).year())
    }

    static let textInset = DictationRow<EmptyView>.textInset

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(info.startedAt.formatted(.dateTime.day())).font(.dayNumber).foregroundStyle(Theme.ink)
                    Text(month).font(.system(size: 11)).foregroundStyle(Theme.quiet)
                }
                .frame(width: Self.textInset, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(info.title).font(.rowTitle).foregroundStyle(Theme.ink).lineLimit(1)
                    Text([info.startedAt.formatted(date: .omitted, time: .shortened), info.participants].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.time).foregroundStyle(Theme.quiet).lineLimit(1)
                }
                Spacer(minLength: 12)
                Text(MeetingFormat.duration(of: info)).font(.time).foregroundStyle(Theme.quiet).padding(.trailing, 12)
                Chevron()
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .rowHover(hovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(info.title + ", " + MeetingFormat.summary(of: info))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, action)
    }
}
