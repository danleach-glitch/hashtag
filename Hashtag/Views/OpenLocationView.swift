import SwiftUI

/// File → Open Location… (⌘L): paste a GitHub or other Markdown link. The same panel shows progress
/// and errors for every web fetch, and asks first when the link arrived from outside the app.
@Observable
final class OpenLocationModel {
    var text = ""
    var busy = false
    var error: String?
    /// Set when a `hashtag://` link asked for this address: the user must press Open themselves.
    var askedByLink = false
    /// Bumped to put the keyboard back in the address field (on show, and after an error).
    var focusToken = 0

    /// The site the address belongs to, shown on its own line so a long link can't hide it.
    var host: String? {
        let text = text.contains("://") ? text : "https://" + text
        return URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))?.host()
    }
}

final class OpenLocationController: NSWindowController, NSWindowDelegate {
    static let shared = OpenLocationController()
    let model = OpenLocationModel()
    private var task: Task<Void, Never>?

    private init() {
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        panel.title = "Open Location"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        super.init(window: panel)
        panel.contentViewController = NSHostingController(rootView: OpenLocationView(controller: self, model: model))
        panel.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// With no URL: an empty field to paste into. With one: fetch straight away, unless `askFirst`.
    /// Shown as a sheet on the window in front (so it can't slip behind it), or by itself when no
    /// window is open.
    func show(url: URL? = nil, askFirst: Bool = false) {
        let showing = window?.isVisible == true
        // A link from outside never replaces a fetch in progress, a question already showing, or
        // an address being typed.
        if askFirst, showing, model.busy || model.askedByLink || !model.text.isEmpty {
            NSSound.beep()
            return
        }
        task?.cancel()
        model.busy = false
        model.error = nil
        model.askedByLink = askFirst
        model.text = url?.absoluteString ?? ""
        model.focusToken += 1
        if let window, !showing {
            if let parent = NSApp.mainWindow ?? AppController.shared.controllers.last?.window, parent.isVisible, parent.attachedSheet == nil {
                parent.beginSheet(window)
            } else {
                window.center()
                showWindow(nil)
                window.makeKeyAndOrderFront(nil)
            }
        }
        if url != nil, !askFirst { submit() }
    }

    func submit() {
        var text = model.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !model.busy else { return }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host()?.contains(".") == true else {
            // (A link from outside is shown, not typed: there is nowhere to paste a better one.)
            fail(model.askedByLink ? "That isn’t a web address Hashtag can open."
                 : "That doesn’t look like a web address. Paste a link such as https://github.com/owner/repo.")
            return
        }
        model.error = nil
        model.busy = true
        AccessibilityNotification.Announcement("Fetching").post()
        task = Task {
            do {
                try await AppController.shared.fetchAndOpen(url)
                guard !Task.isCancelled else { return }
                model.busy = false
                dismiss()
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                model.busy = false
                fail((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func fail(_ message: String) {
        model.error = message
        model.focusToken += 1
        AccessibilityNotification.Announcement("Error: \(message)").post()
    }

    func cancel() {
        task?.cancel()
        model.busy = false
        dismiss()
    }

    private func dismiss() {
        guard let window else { return }
        if let parent = window.sheetParent { parent.endSheet(window) } else { window.close() }
        model.text = ""
        model.askedByLink = false
    }

    func windowDidBecomeKey(_ notification: Notification) { window?.focusFirstTextField() }

    func windowWillClose(_ notification: Notification) {
        task?.cancel()
        model.busy = false
        model.text = ""
        model.askedByLink = false
    }
}

private struct OpenLocationView: View {
    let controller: OpenLocationController
    @Bindable var model: OpenLocationModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.askedByLink ? "Open this address in Hashtag?" : "Open a Markdown link")
                .font(.headline)
            Text(model.askedByLink
                 ? "Another app or a web page asked Hashtag to download this and show it. Only continue if you expected it."
                 : "GitHub and GitLab pages, gists, or any address ending in .md.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.askedByLink, let host = model.host {
                LabeledContent("From") { Text(host).fontWeight(.semibold).textSelection(.enabled) }
                    .accessibilityElement(children: .combine)
            }
            if model.askedByLink {
                // A link from outside is shown as it arrived, in full: it is the thing being
                // agreed to, so it wraps and can be selected and copied, but not changed.
                Text(model.text)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    // A very long address is cut in its middle, never at its end: the end is
                    // where a link says what it really fetches.
                    .lineLimit(8)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6))
                    .accessibilityLabel("Web address: \(model.text)")
            } else {
                TextField("https://github.com/owner/repo/blob/main/README.md", text: $model.text)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    // Read-only rather than disabled while fetching, so it keeps the keyboard.
                    .allowsHitTesting(!model.busy)
                    .onSubmit { controller.submit() }
                    .accessibilityLabel("Web address")
            }
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Error: \(error)")
            }
            HStack {
                if model.busy {
                    ProgressView().controlSize(.small)
                    Text("Fetching…").foregroundStyle(.secondary)
                }
                Spacer()
                // For a link from outside no plain key opens (the request may land while you are
                // typing elsewhere): Esc cancels, Return does nothing, ⌘Return opens. The same as
                // the other question a link can raise (AppController.confirmOutside).
                if model.askedByLink {
                    Text("⌘Return opens").font(.caption).foregroundStyle(.secondary)
                    Button("Open") { controller.submit() }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(model.busy)
                    Button("Cancel", role: .cancel) { controller.cancel() }
                        .keyboardShortcut(.cancelAction)
                } else {
                    Button("Cancel", role: .cancel) { controller.cancel() }
                        .keyboardShortcut(.cancelAction)
                    Button("Open") { controller.submit() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.busy || model.text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear { focused = true }
        .onChange(of: model.focusToken) { focused = true }
        .onExitCommand { controller.cancel() }
    }
}
