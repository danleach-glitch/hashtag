import SwiftUI
import UniformTypeIdentifiers

/// A proper macOS settings window: toolbar tabs, one pane per area. Opened from the app menu (⌘,).
final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    enum Pane: Int { case general, reading, editor }

    private init() {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        func pane(_ title: String, _ symbol: String, _ view: some View) -> NSTabViewItem {
            let host = NSHostingController(rootView: view.environment(AppSettings.shared))
            host.sizingOptions = .preferredContentSize
            // A toolbar-style tab view titles the window after the selected pane's controller.
            host.title = title
            let item = NSTabViewItem(viewController: host)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            return item
        }
        tabs.addTabViewItem(pane("General", "gearshape", GeneralSettings()))
        tabs.addTabViewItem(pane("Reading", "textformat", ReadingSettings()))
        tabs.addTabViewItem(pane("Editor", "square.and.pencil", EditorSettings()))
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.title = "General"
        window.isReleasedWhenClosed = false
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Dead centre over the window you're working in (or the screen), not AppKit's upper-third `center()`.
    private func centre(_ window: NSWindow) {
        window.layoutIfNeeded()
        let size = window.frame.size
        let parent = NSApp.mainWindow.flatMap { $0 === window ? nil : $0 }
        guard let area = parent?.frame ?? (NSApp.mainWindow?.screen ?? NSScreen.main)?.visibleFrame else {
            window.center()
            return
        }
        var origin = NSPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
        if let screen = (parent?.screen ?? NSScreen.main)?.visibleFrame {
            origin.x = min(max(origin.x, screen.minX), screen.maxX - size.width)
            origin.y = min(max(origin.y, screen.minY), screen.maxY - size.height)
        }
        window.setFrameOrigin(origin)
    }

    func show(_ pane: Pane? = nil) {
        if let pane, let tabs = window?.contentViewController as? NSTabViewController {
            tabs.selectedTabViewItemIndex = pane.rawValue
        }
        if let window, !window.isVisible { centre(window) }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct SettingsPane<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .frame(width: 480)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct ReadingSettings: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        SettingsPane {
            Section {
                Picker("Appearance", selection: $settings.theme) {
                    Label("System", systemImage: "circle.lefthalf.filled").tag(AppSettings.Theme.system)
                    Label("Light", systemImage: "sun.max").tag(AppSettings.Theme.light)
                    Label("Dark", systemImage: "moon").tag(AppSettings.Theme.dark)
                }
                .pickerStyle(.segmented)
            }
            Section("Text") {
                Picker("Font", selection: $settings.font) {
                    ForEach(AppSettings.BodyFont.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Size") {
                    HStack(spacing: 10) {
                        Button("Smaller Text", systemImage: "textformat.size.smaller") { settings.zoom(-1) }
                            .labelStyle(.iconOnly).buttonStyle(.borderless).help("Smaller text (⌘−)")
                        Slider(value: $settings.fontSize, in: AppSettings.fontSizeRange, step: 1) { Text("Size") }
                            .labelsHidden()
                            .frame(width: 160)
                            .accessibilityValue("\(Int(settings.fontSize)) points")
                        Button("Bigger Text", systemImage: "textformat.size.larger") { settings.zoom(1) }
                            .labelStyle(.iconOnly).buttonStyle(.borderless).help("Bigger text (⌘+)")
                        Text("\(Int(settings.fontSize)) pt")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                Picker("Line width", selection: $settings.width) {
                    ForEach(AppSettings.Width.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section {
                Toggle("Reading time and word count", isOn: $settings.showReadingTime)
                Toggle("Progress bar", isOn: $settings.showProgressBar)
                Toggle("Preview linked files", isOn: $settings.linkPreviews)
                Toggle("Reopen files where you left off", isOn: $settings.rememberPosition)
            } header: {
                Text("Reading aids")
            }
            Section {
                Toggle("Load remote images", isOn: $settings.loadRemoteImages)
            } header: {
                Text("Privacy")
            } footer: {
                Text("When off, images from the web show a placeholder, so opening a document never tells a server you read it.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct EditorSettings: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        SettingsPane {
            Section("Text") {
                LabeledContent("Font size") {
                    Stepper("\(Int(settings.editorFontSize)) pt", value: $settings.editorFontSize, in: 10...24)
                }
            }
        }
    }
}

struct GeneralSettings: View {
    @State private var isDefault = false
    @State private var downloads = 0
    @State private var edited: [URL] = []
    @State private var confirmClear = false

    var body: some View {
        SettingsPane {
            Section("Default app") {
                LabeledContent("Open .md files with Hashtag") {
                    if isDefault {
                        Label("Default", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Make Default") { makeDefault() }
                    }
                }
            }
            Section("Recent files") {
                LabeledContent("Open Recent list") {
                    Button("Clear") { Recents.clear() }
                        .accessibilityLabel("Clear the Open Recent list")
                }
            }
            Section {
                LabeledContent("Documents opened from the web") {
                    HStack {
                        Text(downloads == 0 ? "None" : ByteCountFormatter.string(fromByteCount: Int64(downloads), countStyle: .file))
                            .foregroundStyle(.secondary)
                        Button("Clear") {
                            Task {
                                // Downloads you've edited are yours: ask before they go.
                                edited = await RemoteDocs.editedCopies()
                                if edited.isEmpty { await clear(keepingEdited: false) } else { confirmClear = true }
                            }
                        }
                        .disabled(downloads == 0)
                        .accessibilityLabel("Clear downloaded documents")
                    }
                }
            } header: {
                Text("Downloads")
            } footer: {
                Text("Kept so links between them keep working. Anything not opened for 30 days is removed automatically, except documents you’ve edited.")
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { checkDefault() }
        .task { downloads = await RemoteDocs.cacheSize() }
        .confirmationDialog(edited.count == 1 ? "One download may have your edits" : "\(edited.count) downloads may have your edits",
                            isPresented: $confirmClear) {
            // Each button says what it clears; "Keep…" read like a second Cancel.
            Button("Clear Unedited Only") { Task { await clear(keepingEdited: true) } }
            Button("Clear Everything", role: .destructive) { Task { await clear(keepingEdited: false) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Clearing everything deletes your changes to: \(Self.describe(edited)).")
        }
    }

    /// "README.md (github.com/owner/repo), notes.md (example.com/docs)…": the name alone is often
    /// the same for every one of them.
    static func describe(_ files: [URL]) -> String {
        let names = files.prefix(5).map { file in
            RemoteDocs.place(ofLocal: file).map { "\(file.lastPathComponent) (\($0))" } ?? file.lastPathComponent
        }
        return names.joined(separator: ", ") + (files.count > 5 ? " and \(files.count - 5) more" : "")
    }

    private func clear(keepingEdited: Bool) async {
        await RemoteDocs.clearCache(keepingEdited: keepingEdited)
        downloads = await RemoteDocs.cacheSize()
    }

    private static let markdownType = UTType(importedAs: "net.daringfireball.markdown")

    private func checkDefault() {
        let current = NSWorkspace.shared.urlForApplication(toOpen: Self.markdownType)
        isDefault = current?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
    }

    private func makeDefault() {
        Task {
            try? await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: Self.markdownType)
            checkDefault()
        }
    }
}
