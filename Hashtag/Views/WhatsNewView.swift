import SwiftUI

/// One version's notes, read from the bundled Release Notes (CHANGELOG.md) so the What's New
/// window and the notes never disagree: the `## <version>` section, its opening paragraphs and its
/// `### ` groups of `- ` items.
nonisolated struct WhatsNew: Equatable, Sendable {
    struct Group: Equatable, Sendable {
        var title: String
        var items: [String]
    }
    var version: String
    /// The section's heading id in the notes, to open them at this version.
    var anchor: String
    var intro: [String] = []
    var groups: [Group] = []

    var isEmpty: Bool { intro.isEmpty && groups.allSatisfy { $0.items.isEmpty } }

    /// The section for `version`. Its heading may say more after the number (`## 1.1.0 (May 2027)`).
    static func parse(_ markdown: String, version: String) -> WhatsNew? {
        var notes: WhatsNew?
        var slugger = Slugger()
        var fence = false
        var paragraph: [String] = []
        // A line that carries on the last item or paragraph, rather than starting a new one.
        var continuesItem = false

        func endParagraph() {
            if !paragraph.isEmpty { notes?.intro.append(paragraph.joined(separator: " ")) }
            paragraph = []
        }

        for raw in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") { fence.toggle(); continue }
            if fence { continue }
            if line.hasPrefix("#") {
                // Every heading takes an id, so the anchor matches the page's when versions repeat a name.
                let level = line.prefix(while: { $0 == "#" }).count
                let text = line.dropFirst(level).trimmingCharacters(in: .whitespaces)
                let id = slugger.slug(text)
                if level <= 2 {
                    if notes != nil { break }
                    if level == 2, sameVersion(text.split(separator: " ").first.map(String.init) ?? "", version) {
                        notes = WhatsNew(version: version, anchor: id)
                    }
                    continue
                }
                guard notes != nil else { continue }
                endParagraph()
                notes?.groups.append(Group(title: text, items: []))
                continuesItem = false
                continue
            }
            guard notes != nil else { continue }
            if line.isEmpty { endParagraph(); continuesItem = false; continue }
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                endParagraph()
                if notes!.groups.isEmpty { notes!.groups.append(Group(title: "", items: [])) }
                notes!.groups[notes!.groups.count - 1].items.append(String(line.dropFirst(2)))
                continuesItem = true
            } else if continuesItem, var group = notes!.groups.popLast(), let last = group.items.popLast() {
                group.items.append(last + " " + line)
                notes!.groups.append(group)
            } else {
                paragraph.append(line)
            }
        }
        endParagraph()
        notes?.groups.removeAll { $0.items.isEmpty }
        return notes?.isEmpty == false ? notes : nil
    }

    /// `1.1` and `1.1.0` (and `v1.1`) name the same version.
    static func sameVersion(_ a: String, _ b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            var p = s.trimmingPrefix("v").split(separator: ".").map { Int($0) ?? -1 }
            while p.last == 0 { p.removeLast() }
            return p
        }
        return !a.isEmpty && parts(a) == parts(b)
    }

    /// This build's notes, if the Release Notes have a section for it.
    @MainActor static var current: WhatsNew? {
        guard let url = ProjectLinks.bundled(.releaseNotes),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return parse(text, version: AppVersion.current)
    }
}

enum AppVersion {
    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
}

final class WhatsNewWindowController: NSWindowController {
    static let shared = WhatsNewWindowController()

    private init() {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: true)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.title = "What’s New in Hashtag"
        window.isReleasedWhenClosed = false
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Shows this version's notes; does nothing if the Release Notes have none for it.
    @discardableResult
    func show() -> Bool {
        guard let notes = WhatsNew.current else { return false }
        let host = NSHostingController(rootView: WhatsNewView(notes: notes) { [weak self] in self?.close() })
        host.sizingOptions = .preferredContentSize
        window?.contentViewController = host
        // Sized before it's centred: centring an empty window puts its corner in the middle.
        window?.setContentSize(host.view.fittingSize)
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        return true
    }
}

struct WhatsNewView: View {
    let notes: WhatsNew
    let done: () -> Void
    /// The list scrolls only when it is taller than this.
    private let tallest: CGFloat = 380

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 72, height: 72)
                    .accessibilityHidden(true)
                Text("What’s New in Hashtag")
                    .font(.title.weight(.semibold))
                Text("Version \(notes.version)")
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 26)
            .padding(.bottom, 14)

            Divider()
            CappedHeight(tallest: tallest) {
                ScrollView { paddedList }
                paddedList.hidden()
            }
            Divider()

            HStack {
                Button("Release Notes") {
                    if let url = ProjectLinks.bundled(.releaseNotes) {
                        AppController.shared.open(url, atHeading: notes.anchor)
                    }
                    done()
                }
                Spacer()
                Button("Continue", action: done)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .frame(width: 480)
        .onExitCommand(perform: done)
    }

    private var paddedList: some View {
        list.padding(.horizontal, 28).padding(.vertical, 18)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(notes.intro.enumerated()), id: \.offset) { _, text in
                Text(inline(text))
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(notes.groups.enumerated()), id: \.offset) { _, group in
                VStack(alignment: .leading, spacing: 6) {
                    if !group.title.isEmpty {
                        Text(inline(group.title)).font(.headline)
                    }
                    ForEach(Array(group.items.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•").foregroundStyle(.secondary).accessibilityHidden(true)
                            Text(inline(item))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    /// Bold, italics, code and links, as the notes write them.
    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

/// Its first view (the scroll view) as tall as its second (the same content, unscrolled, never
/// shown) needs, up to `tallest`. Measured in one layout pass, so the window has its real size
/// before it is centred and doesn't jump once it's on screen.
private struct CappedHeight: Layout {
    let tallest: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width
        let natural = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: width ?? natural.width, height: min(natural.height, tallest))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        subviews[1].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: 0))
    }
}
