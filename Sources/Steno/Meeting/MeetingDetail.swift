import AppKit
import SwiftUI

/// Ein beendetes Meeting zum Nachlesen.
struct MeetingDetailView: View {
    let item: MeetingLibrary.Item
    let library: MeetingLibrary
    @ObservedObject var navigation: Navigation
    @ObservedObject private var summaries = MeetingSummaries.shared
    @State private var file: MeetingFile?
    @State private var unreadable = false
    @State private var copied = false
    @State private var confirmTrash = false
    @State private var trashFailed = false
    @State private var saveFailed = false
    /// Der Stand vor der letzten Änderung an den Personen.
    @State private var previous: MeetingFile?

    var body: some View {
        ScrollViewReader { scroll in page { show($0, scroll) } }
    }

    private func page(show: @escaping (TimeInterval) -> Void) -> some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 16) {
                back
                PageHeader(title: item.info.title, subtitle: MeetingFormat.summary(of: item.info))
                actions
                if trashFailed { MeetingBanner(text: L("Das Meeting ließ sich nicht in den Papierkorb legen.")) }
                if saveFailed { MeetingBanner(text: MeetingError.folderUnavailable(item.folder.lastPathComponent).localizedDescription) }
            }

            if let summary = file?.summary {
                SummaryView(summary: summary, show: show)
            } else if let status = summaries.status(of: item.folder) {
                SummaryStatus(status: status)
            }

            if let file {
                if file.entries.isEmpty {
                    EmptyNote(title: L("Keine Einträge."))
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        RowDivider().padding(.bottom, 14)
                        PeopleBar(info: file.info, edit: editPeople, undo: previous.map { old in { undoPeople(to: old) } })
                        MeetingTimeline(entries: file.entries, info: file.info, folder: item.folder, edit: editPeople)
                    }
                    .padding(.top, -14)
                }
            } else if unreadable {
                EmptyNote(title: L("Dieses Meeting lässt sich nicht lesen.")) {
                    Button(L("Im Finder zeigen"), action: reveal).buttonStyle(.pill)
                }
            }
        }
        .task(id: item.id) {
            trashFailed = false
            saveFailed = false
            previous = nil
            file = MeetingStore.read(item.folder)
            unreadable = file == nil
        }
        .onChange(of: summaries.status(of: item.folder)) { _, status in
            if status == nil { file = MeetingStore.read(item.folder) ?? file }
        }
        .confirmationDialog(L("Dieses Meeting in den Papierkorb legen?"), isPresented: $confirmTrash) {
            Button(L("In den Papierkorb"), role: .destructive) {
                // Nur bei Erfolg zurück zur Liste – sonst stünde das Meeting dort kommentarlos weiter.
                if library.trash(item) { navigation.meeting = nil } else { trashFailed = true }
            }
        } message: {
            Text(L("Protokoll und Bilder liegen danach im Papierkorb."))
        }
    }

    private var back: some View {
        Button { navigation.meeting = nil } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold)).accessibilityHidden(true)
                Text(L("Meetings"))
            }
        }
        .buttonStyle(.pill(.plain))
        .keyboardShortcut(.leftArrow, modifiers: .command)  // ⌘[ gibt es auf deutschen Tastaturen nicht
        .help(L("Meetings") + " (⌘←)")
        .padding(.leading, -12)
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button(action: copyMarkdown) {
                HStack(spacing: 6) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 11, weight: .medium)).frame(width: 14)
                    Text(copied ? L("Kopiert") : L("Markdown kopieren"))
                }
            }
            .buttonStyle(.pill)
            .disabled(file == nil)
            Button(L("Im Finder zeigen"), action: reveal).buttonStyle(.pill)
            if canSummarize { Button(L("Zusammenfassen")) { summaries.add(item.folder) }.buttonStyle(.pill) }
            Spacer(minLength: 12)
            IconButton(symbol: "trash", name: L("In den Papierkorb"), size: 28) { confirmTrash = true }.padding(.trailing, -7)
        }
    }

    /// Für Meetings von früher, und falls es beim ersten Mal nicht geklappt hat.
    private var canSummarize: Bool {
        guard let file, file.summary == nil, summaries.isAvailable, [nil, .failed].contains(summaries.status(of: item.folder)) else { return false }
        return file.entries.contains { if case .speech = $0.kind { return true } else { return false } }
    }

    /// Rollt zu dem Beitrag, der zu dieser Zeit beginnt.
    private func show(_ offset: TimeInterval, _ scroll: ScrollViewProxy) {
        guard let entry = file?.entries.min(by: { abs($0.offset - offset) < abs($1.offset - offset) }) else { return }
        withAnimation { scroll.scrollTo(entry.id, anchor: .center) }
    }

    private func reveal() { NSWorkspace.shared.open(item.folder) }

    /// Namen und Zuordnungen gelten sofort, auch in Protokoll.md.
    private func editPeople(_ change: PeopleChange) {
        guard let old = file else { return }
        var changed = old
        changed.apply(change)
        guard changed != old else { return }
        previous = old
        keep(changed)
    }

    private func undoPeople(to old: MeetingFile) {
        previous = nil
        var old = old
        old.summary = file?.summary  // kann seitdem fertig geworden sein
        keep(old)
    }

    private func keep(_ changed: MeetingFile) {
        saveFailed = !MeetingStore.update(changed, in: item.folder)
        file = changed
        library.reload()
    }

    private func copyMarkdown() {
        guard let file else { return }
        TextInsertion.copy(MeetingMarkdown.render(file))
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
    }
}
