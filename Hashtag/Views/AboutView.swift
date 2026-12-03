import SwiftUI

/// Links used by the About window and the Help menu.
enum ProjectLinks {
    static let repo = URL(string: "https://github.com/danleach-glitch/hashtag")!
    static let discussions = URL(string: "https://github.com/danleach-glitch/hashtag/discussions")!
    static let newIssue = URL(string: "https://github.com/danleach-glitch/hashtag/issues/new?template=bug_report.yml")!
    static let releases = URL(string: "https://github.com/danleach-glitch/hashtag/releases")!

    /// Documents that ship inside the app, so they work offline and match this build. They open
    /// for reading only (`Workspace.isReadOnly`) and aren't remembered in Recents or the session.
    enum Doc: String {
        case guide = "Hashtag Guide", releaseNotes = "Release Notes", licence = "Licence"
        case acknowledgements = "Acknowledgements", thirdParty = "Third-Party Licences"
    }
    static func bundled(_ doc: Doc) -> URL? {
        Bundle.main.url(forResource: doc.rawValue, withExtension: "md", subdirectory: "web/docs")
    }
    static func show(_ doc: Doc) {
        if let url = bundled(doc) { AppController.shared.open(url, addToRecents: false) }
    }
    /// A small folder of notes to try the sidebar, tags, links and graph on. Read only, like the docs.
    static var sampleFolder: URL? {
        guard let url = Bundle.main.resourceURL?.appending(path: "web/docs/Sample Folder", directoryHint: .isDirectory),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }
    static func showSampleFolder() {
        if let url = sampleFolder { AppController.shared.open(url, addToRecents: false) }
    }
}

final class AboutWindowController: NSWindowController {
    static let shared = AboutWindowController()

    private init() {
        let host = NSHostingController(rootView: AboutView())
        host.sizingOptions = .preferredContentSize
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.title = "About Hashtag"
        window.isReleasedWhenClosed = false
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show() {
        if window?.isVisible != true { window?.center() }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct AboutView: View {
    @Environment(\.openURL) private var openURL

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Version \(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 112, height: 112)
                    .accessibilityHidden(true)
                Text("Hashtag")
                    .font(.largeTitle.weight(.semibold))
                Text("A quiet, fast Markdown reader for the Mac.")
                    .foregroundStyle(.secondary)
                Text(version)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .padding(.top, 2)
            }
            .padding(.top, 28)

            VStack(spacing: 4) {
                Text("Made by **Dan Leach**")
                Text("Free and open source under the MIT licence.")
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .multilineTextAlignment(.center)
            .padding(.top, 18)

            HStack(spacing: 10) {
                Button {
                    openURL(ProjectLinks.discussions)
                } label: {
                    Label("Feedback on GitHub", systemImage: "bubble.left.and.text.bubble.right")
                }
                .buttonStyle(.borderedProminent)
                Button {
                    openURL(ProjectLinks.repo)
                } label: {
                    Label("Source on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                }
            }
            .controlSize(.large)
            .padding(.top, 20)

            // What's new first, then the three about credit and licences. One row when it fits,
            // two when the text is larger.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { documentLinks }
                VStack(spacing: 8) {
                    HStack(spacing: 14) { releaseNotes; acknowledgements }
                    HStack(spacing: 14) { licence; thirdParty }
                }
            }
            .buttonStyle(.link)
            .font(.caption)
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 22)
        }
        .frame(width: 400)
    }

    private var releaseNotes: some View { Button("Release Notes") { ProjectLinks.show(.releaseNotes) } }
    private var acknowledgements: some View { Button("Acknowledgements") { ProjectLinks.show(.acknowledgements) } }
    private var licence: some View { Button("Licence") { ProjectLinks.show(.licence) } }
    private var thirdParty: some View { Button("Third-Party Licences") { ProjectLinks.show(.thirdParty) } }

    @ViewBuilder private var documentLinks: some View {
        releaseNotes
        acknowledgements
        licence
        thirdParty
    }
}
