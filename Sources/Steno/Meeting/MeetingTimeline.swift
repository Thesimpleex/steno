import AppKit
import SwiftUI

extension View {
    /// Der Name vor dem Gesagten: „Du“ in Tinte, die anderen einen Ton leiser. Bewusst ohne Fläche – auffallen soll der Text.
    func speakerName(_ speaker: Speaker) -> some View {
        font(.system(size: 12.5, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(speaker == .you ? Theme.ink : Theme.quiet)
    }
}

/// So breit ist ein Name in der Spalte für die Sprecher.
func speakerNameWidth(_ name: String) -> CGFloat {
    ceil((name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold)]).width)
}

/// Die Einträge eines Meetings untereinander. Mit `remove` lassen sie sich löschen (laufendes Meeting),
/// ohne ist die Zeitleiste nur zum Lesen. Mit `edit` öffnet der Name ein Menü, das Abschnitte einer anderen Person gibt.
struct MeetingTimeline: View, Equatable {
    let entries: [MeetingEntry]
    let info: MeetingInfo
    /// Ordner des Meetings; dort liegen die Bilder.
    let folder: URL?
    var remove: ((MeetingEntry) -> Void)?
    var edit: PeopleEdit?

    /// Die Pegel ändern sich oft; die Zeitleiste soll dann nicht neu gebaut werden. `remove` und `edit` zählen nicht mit:
    /// Es ist immer dasselbe Meeting.
    static func == (a: Self, b: Self) -> Bool {
        a.entries == b.entries && a.info.othersLabel == b.info.othersLabel && a.info.people == b.info.people && a.folder == b.folder
    }

    /// So breit ist die Spalte für die Sprecher: wie der längste Name, damit keiner abgeschnitten wird.
    /// Mindestens so breit wie „Aufgabe“ samt Symbol.
    private var labelWidth: CGFloat {
        let kinds = max(speakerNameWidth(L("Aufgabe")), speakerNameWidth(L("Notiz")), speakerNameWidth(L("Bild"))) + EntryRow.iconWidth
        let names = ([info.othersLabel, L("Du")] + info.distinctPeople.map(\.label)).map(speakerNameWidth)
        return min(max(names.max()!, kinds) + 2, 132)
    }

    /// „1:02:15“ braucht mehr Platz als „12:40“.
    private var timeWidth: CGFloat { (entries.map(\.offset).max() ?? 0) >= 3600 ? 58 : 46 }

    /// Wer an dieser Stelle spricht; bei Notizen, Bildern und außerhalb der Liste niemand.
    private func speaker(at index: Int) -> String {
        entries.indices.contains(index) ? info.speakerName(of: entries[index]) : ""
    }

    /// Was unter einem Namen steht: dieser Abschnitt und die folgenden, bis jemand anderes spricht.
    private func run(from index: Int) -> [MeetingEntry.ID] {
        let name = speaker(at: index)
        return entries[index...].prefix { info.speakerName(of: $0) == name && $0.isFromOthers }.map(\.id)
    }

    var body: some View {
        let timeWidth = self.timeWidth, labelWidth = self.labelWidth  // einmal messen, nicht für jede Zeile
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                let first = speaker(at: index) != speaker(at: index - 1)
                EntryRow(entry: entry, namesSpeaker: first, info: info, run: first && edit != nil ? run(from: index) : [entry.id],
                         timeWidth: timeWidth, labelWidth: labelWidth, folder: folder, remove: remove, edit: edit)
            }
        }
    }
}

private struct EntryRow: View {
    static let iconWidth: CGFloat = 20

    let entry: MeetingEntry
    /// Spricht dieselbe Person weiter, steht ihr Name nicht noch einmal da – wie im Textbuch.
    let namesSpeaker: Bool
    let info: MeetingInfo
    /// Die Abschnitte, für die der Name an dieser Zeile steht.
    let run: [MeetingEntry.ID]
    let timeWidth: CGFloat
    let labelWidth: CGFloat
    let folder: URL?
    let remove: ((MeetingEntry) -> Void)?
    let edit: PeopleEdit?
    @State private var hovering = false
    /// War die Maus schon einmal hier? Tausend Menüs, die niemand sieht, machten lange Protokolle doppelt so träge.
    @State private var touched = false

    private var readOnly: Bool { remove == nil }

    @ViewBuilder var body: some View {
        let row = content
            .padding(.vertical, isMark ? 12 : 7)
            .contentShape(Rectangle())
        // Nur mit Löschen ein Menü: Beim Lesen soll das Menü der Textauswahl (Kopieren) nicht von einem leeren verdeckt werden.
        if let remove {
            row.contextMenu { Button(L("Eintrag löschen"), role: .destructive) { remove(entry) } }
        } else {
            row
        }
    }

    private var isMark: Bool {
        if case .mark = entry.kind { return true }
        return false
    }

    @ViewBuilder private var content: some View {
        switch entry.kind {
        case .speech(let speaker, let text):
            line {
                if let edit, speaker == .others, info.people != nil, namesSpeaker || touched {
                    // In den folgenden Zeilen derselben Person zeigt erst die Maus den Namen – auch die lassen sich so einzeln ändern.
                    SpeakerMenu(entry: entry, info: info, run: run, edit: edit).opacity(namesSpeaker || hovering ? 1 : 0)
                } else {
                    Text(name).speakerName(speaker).opacity(namesSpeaker ? 1 : 0).accessibilityHidden(true)
                }
            } content: {
                paragraph(text, font: .spoken, lineSpacing: 4).accessibilityLabel(name + ": " + text)
                    .accessibilityActions { if speaker == .others, info.people != nil, let edit { assignments(edit) } }
            }
            .onHover {
                hovering = $0
                if $0 { touched = true }
            }
        // Notizen und Aufgaben hat man selbst getippt, sie stehen deshalb in der Systemschrift.
        case .note(let text):
            line {
                kind("pencil", L("Notiz"))
            } content: {
                paragraph(text, font: .system(size: 13.5, weight: .semibold), lineSpacing: 3)
            }
        case .task(let text):
            line {
                kind("square", L("Aufgabe"))
            } content: {
                paragraph(text, font: .system(size: 13.5, weight: .semibold), lineSpacing: 3)
            }
        case .mark:
            HStack(spacing: 14) {
                time
                HStack(spacing: 10) {
                    Image(systemName: "flag.fill").font(.system(size: 11)).foregroundStyle(Theme.accent)
                    Rectangle().fill(Theme.hairline).frame(height: 1)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("Markierung") + ", " + MeetingMarkdown.timestamp(entry.offset))
        case .image(let name):
            line(alignment: .top) {
                kind("photo", L("Bild"))
            } content: {
                Thumbnail(url: folder?.appendingPathComponent(MeetingFile.imageFolder).appendingPathComponent(name))
            }
        }
    }

    private var name: String { info.speakerName(of: entry) }

    /// Dasselbe wie im Menü am Namen, nur für diesen Absatz – für VoiceOver, das keine Maus über Zeilen führt.
    @ViewBuilder private func assignments(_ edit: @escaping PeopleEdit) -> some View {
        ForEach(info.distinctPeople.filter { $0.id != entry.person }) { person in
            Button(L("Zuordnen: %@", person.label)) { edit(.assign([entry.id], to: person.id)) }
        }
        if info.distinctPeople.contains(where: { $0.id == entry.person }) {
            Button(L("Zuordnen: %@", info.othersLabel)) { edit(.assign([entry.id], to: nil)) }
        }
        Button(L("Zuordnen: %@", L("Neue Person"))) { edit(.assignToNewPerson([entry.id])) }
    }

    private var time: some View {
        Text(MeetingMarkdown.timestamp(entry.offset))
            .font(.time)
            .foregroundStyle(Theme.quiet)
            .frame(width: timeWidth, alignment: .leading)
    }

    private func line<Label: View, Content: View>(alignment: VerticalAlignment = .firstTextBaseline,
                                                  @ViewBuilder label: () -> Label,
                                                  @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: alignment, spacing: 14) {
            time
            label().frame(width: labelWidth, alignment: .leading)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func kind(_ symbol: String, _ name: String) -> some View {
        HStack(spacing: 0) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium)).frame(width: Self.iconWidth, alignment: .leading)
                .accessibilityHidden(true)
            Text(name).font(.system(size: 12.5)).lineLimit(1)
        }
        .foregroundStyle(Theme.quiet)
    }

    @ViewBuilder private func paragraph(_ text: String, font: Font, lineSpacing: CGFloat) -> some View {
        let label = Text(text).font(font).foregroundStyle(Theme.ink).lineSpacing(lineSpacing)
        if readOnly { label.textSelection(.enabled) } else { label }
    }
}

/// Vorschaubild aus dem Bilderordner; ein Klick öffnet die Datei.
private struct Thumbnail: View {
    let url: URL?
    @State private var image: NSImage?

    var body: some View {
        Button {
            if let url { NSWorkspace.shared.open(url) }
        } label: {
            Group {
                if let image {
                    Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: 240, maxHeight: 150)
                } else {
                    Rectangle().fill(Theme.well)
                        .frame(width: 160, height: 100)
                        .overlay(Image(systemName: "photo").foregroundStyle(Theme.quiet))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline))
        }
        .buttonStyle(.plain)
        .help(L("Bild öffnen"))
        .accessibilityLabel(L("Bild öffnen"))
        .task(id: url) { image = await Self.load(url) }
    }

    /// Verkleinert beim Laden, damit große Bildschirmfotos die Liste nicht bremsen; in Punkten halb so groß wie in Pixeln (Retina).
    private static func load(_ url: URL?) async -> NSImage? {
        guard let url else { return nil }
        return await Task.detached(priority: .utility) {
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                           kCGImageSourceThumbnailMaxPixelSize: 640] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
            return NSImage(cgImage: picture, size: NSSize(width: picture.width / 2, height: picture.height / 2))
        }.value
    }
}

// MARK: - Am Ende bleiben

/// Entscheidet, ob eine wachsende Liste dem Ende folgt: Wer nach oben scrollt, wird nicht zurückgeholt;
/// wer unten ankommt, folgt wieder.
struct TailFollow {
    private(set) var following = true
    private var offset: CGFloat = 0
    private var content: CGFloat = 0
    private var viewport: CGFloat = 0

    /// Ein Stück Text, das noch als „unten“ gilt.
    private static let slack: CGFloat = 24

    /// Meldet die neue Lage. Liefert true, wenn ans Ende gescrollt werden soll, weil dort etwas dazukam
    /// oder der sichtbare Ausschnitt kleiner wurde (Meldung eingeblendet, Fenster verkleinert).
    mutating func update(offset: CGFloat, content: CGFloat, viewport: CGFloat) -> Bool {
        defer { (self.offset, self.content, self.viewport) = (offset, content, viewport) }
        if offset + viewport >= content - Self.slack {
            following = true
        } else if offset < self.offset - 0.5 {
            following = false
        }
        return following && (content != self.content || viewport != self.viewport)
    }

    /// Wie `update`, wenn sich nur der sichtbare Ausschnitt geändert hat.
    mutating func resize(to viewport: CGFloat) -> Bool {
        update(offset: offset, content: content, viewport: viewport)
    }
}

/// Lage des Inhalts im Scrollbereich: wie weit gescrollt ist und wie hoch der Inhalt ist.
private struct ScrollMetrics: Equatable {
    var offset: CGFloat = 0
    var content: CGFloat = 0
}

private struct ScrollMetricsKey: PreferenceKey {
    static var defaultValue = ScrollMetrics()
    static func reduce(value: inout ScrollMetrics, nextValue: () -> ScrollMetrics) { value = nextValue() }
}

/// Merkt sich den Stand von `TailFollow`, ohne beim Scrollen die Ansicht neu zu bauen.
private final class TailBox {
    var value = TailFollow()
}

private let scrollSpace = NamedCoordinateSpace.named("following-scroll")
private let scrollEnd = "following-scroll-end"

/// Scrollbereich für die laufende Zeitleiste: neue Einträge erscheinen unten, ohne dass man nachscrollen muss –
/// außer man liest gerade weiter oben.
struct FollowingScroll<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var tail = TailBox()

    var body: some View {
        GeometryReader { outer in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        content
                        Color.clear.frame(height: 1).id(scrollEnd)
                    }
                    // Als Overlay: Aus einem Hintergrund kommt der Wert bei ScrollView-Inhalt nicht an.
                    .overlay(GeometryReader { inner in
                        Color.clear.preference(key: ScrollMetricsKey.self,
                                               value: ScrollMetrics(offset: -inner.frame(in: scrollSpace).minY, content: inner.size.height))
                    }.allowsHitTesting(false))
                }
                .coordinateSpace(scrollSpace)
                .onPreferenceChange(ScrollMetricsKey.self) { metrics in
                    if tail.value.update(offset: metrics.offset, content: metrics.content, viewport: outer.size.height) { scrollToEnd(proxy) }
                }
                .onChange(of: outer.size.height) { _, height in
                    if tail.value.resize(to: height) { scrollToEnd(proxy) }
                }
            }
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            guard tail.value.following else { return }  // inzwischen hat jemand nach oben gescrollt
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(scrollEnd, anchor: .bottom) }
        }
    }
}
