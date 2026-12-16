#if os(macOS)
import AppKit
#else
import Foundation
#endif
import Observation

/// Reading preferences shared by every window, persisted in UserDefaults.
@Observable
final class AppSettings {
    static let shared = AppSettings()

    enum Theme: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: Self { self }
        var label: String { rawValue.capitalized }
    }

    enum Width: String, CaseIterable, Identifiable {
        case narrow, medium, wide, full
        var id: Self { self }
        var label: String { rawValue.capitalized }
    }

    enum BodyFont: String, CaseIterable, Identifiable {
        case sans, serif, mono
        var id: Self { self }
        var label: String {
            switch self {
            case .sans: "Sans"
            case .serif: "Serif"
            case .mono: "Mono"
            }
        }
    }

    static let fontSizeRange: ClosedRange<Double> = 12...28

    #if os(macOS)
    static let defaultFontSize: Double = 16
    #else
    static let defaultFontSize: Double = 17
    #endif

    private let defaults = UserDefaults.standard

    var theme: Theme { didSet { save(theme.rawValue, "theme"); applyAppAppearance() } }
    var width: Width { didSet { save(width.rawValue, "width") } }
    var font: BodyFont { didSet { save(font.rawValue, "font") } }
    var fontSize: Double { didSet { save(fontSize, "fontSize") } }
    var editorFontSize: Double { didSet { save(editorFontSize, "editorFontSize") } }
    var loadRemoteImages: Bool { didSet { save(loadRemoteImages, "loadRemoteImages") } }
    // Reading aids
    var showReadingTime: Bool { didSet { save(showReadingTime, "showReadingTime") } }
    var showProgressBar: Bool { didSet { save(showProgressBar, "showProgressBar") } }
    var linkPreviews: Bool { didSet { save(linkPreviews, "linkPreviews") } }
    var rememberPosition: Bool { didSet { save(rememberPosition, "rememberPosition") } }

    private init() {
        theme = Theme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .system
        width = Width(rawValue: defaults.string(forKey: "width") ?? "") ?? .medium
        font = BodyFont(rawValue: defaults.string(forKey: "font") ?? "") ?? .sans
        let size = defaults.double(forKey: "fontSize")
        fontSize = size == 0 ? Self.defaultFontSize : size
        let editorSize = defaults.double(forKey: "editorFontSize")
        editorFontSize = editorSize == 0 ? 13 : editorSize
        loadRemoteImages = defaults.object(forKey: "loadRemoteImages") as? Bool ?? true
        showReadingTime = defaults.object(forKey: "showReadingTime") as? Bool ?? true
        showProgressBar = defaults.object(forKey: "showProgressBar") as? Bool ?? true
        linkPreviews = defaults.object(forKey: "linkPreviews") as? Bool ?? true
        rememberPosition = defaults.object(forKey: "rememberPosition") as? Bool ?? true
    }

    private func save(_ value: Any, _ key: String) { defaults.set(value, forKey: key) }

    func applyAppAppearance() {
        // (On iOS the root view follows the setting: see HashtagMobileApp.)
        #if os(macOS)
        switch theme {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        #endif
    }

    func zoom(_ delta: Double) {
        fontSize = min(max(fontSize + delta, Self.fontSizeRange.lowerBound), Self.fontSizeRange.upperBound)
    }

    /// Everything the web renderer needs, in one value so views can watch it with onChange.
    var webAppearance: [String: String] {
        ["theme": theme.rawValue, "width": width.rawValue, "font": font.rawValue, "fontSize": String(Int(fontSize)),
         "stats": showReadingTime ? "1" : "0", "progress": showProgressBar ? "1" : "0", "previews": linkPreviews ? "1" : "0"]
    }
}
