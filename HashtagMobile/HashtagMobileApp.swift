import SwiftUI

@main
struct HashtagMobileApp: App {
    private let navigator = Navigator.shared
    private let settings = AppSettings.shared

    var body: some Scene {
        WindowGroup {
            HomeView()
                .background(WindowAppearance(theme: settings.theme))
                .onOpenURL { navigator.open(link: $0) }
                .task {
                    #if DEBUG
                    debugOpen()
                    #endif
                    await Drafts.reclaim()
                    await RemoteDocs.prune()
                }
        }
    }

    #if DEBUG
    /// For screenshots without touching the phone: HASHTAG_OPEN is "guide", "sample", a path inside
    /// the sample folder, a full path (~ is the app’s own folder), or a web address. With a path, HASHTAG_EDIT starts in the editor.
    private func debugOpen() {
        guard var what = ProcessInfo.processInfo.environment["HASHTAG_OPEN"] else { return }
        if what.hasPrefix("~/") { what = NSHomeDirectory() + what.dropFirst() }
        switch what {
        case "guide": navigator.open(DocumentPlace(url: Documents.guide))
        case "sample": navigator.openFolder(Documents.sample)
        case _ where what.hasPrefix("/"):
            if ProcessInfo.processInfo.environment["HASHTAG_EDIT"] != nil { navigator.open(DocumentPlace(url: URL(filePath: what), editing: true)) }
            else { navigator.open(picked: URL(filePath: what)) }
        case _ where what.contains("://"): if let url = URL(string: what) { navigator.fetch(url) }
        default:
            navigator.openFolder(Documents.sample)
            navigator.open(DocumentPlace(url: Documents.sample.appending(path: what),
                                         search: ProcessInfo.processInfo.environment["HASHTAG_FIND"]))
        }
    }
    #endif
}

/// Sets light or dark on the window, so a sheet that is already open changes too: `preferredColorScheme` leaves it as it was.
private struct WindowAppearance: UIViewRepresentable {
    let theme: AppSettings.Theme

    final class Probe: UIView {
        var style = UIUserInterfaceStyle.unspecified { didSet { window?.overrideUserInterfaceStyle = style } }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            window?.overrideUserInterfaceStyle = style
        }
    }

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.style = switch theme {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

extension Color {
    /// The page's own background (--bg in reader.css), so nothing flashes while it loads.
    static let page = Color(uiColor: UIColor {
        $0.userInterfaceStyle == .dark ? UIColor(red: 0x17 / 255, green: 0x18 / 255, blue: 0x1b / 255, alpha: 1) : .white
    })
}
