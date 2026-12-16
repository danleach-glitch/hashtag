import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    private let navigator = Navigator.shared
    @Bindable private var settings = AppSettings.shared
    @State private var downloads: Int?

    var body: some View {
        NavigationStack {
            Form {
                Section("Text") {
                    Stepper(value: $settings.fontSize, in: AppSettings.fontSizeRange, step: 1) {
                        LabeledContent("Size", value: "\(Int(settings.fontSize))")
                    }
                    Picker("Font", selection: $settings.font) { ForEach(AppSettings.BodyFont.allCases) { Text($0.label).tag($0) } }
                    Picker("Appearance", selection: $settings.theme) { ForEach(AppSettings.Theme.allCases) { Text($0.label).tag($0) } }
                }
                Section("Reading") {
                    Toggle("Reading time", isOn: $settings.showReadingTime)
                    Toggle("Progress bar", isOn: $settings.showProgressBar)
                    Toggle("Reopen where I stopped", isOn: $settings.rememberPosition)
                }
                Section {
                    Toggle("Load remote images", isOn: $settings.loadRemoteImages)
                    LabeledContent("Downloads", value: downloads.map { $0.formatted(.byteCount(style: .file)) } ?? "…")
                    Button("Clear Downloads", role: .destructive) {
                        Task {
                            await RemoteDocs.clearCache(keepingEdited: false)
                            downloads = await RemoteDocs.cacheSize()
                        }
                    }
                    .disabled(downloads ?? 0 == 0)
                } header: { Text("Web") } footer: {
                    Text("With remote images off, a document you read contacts no server. Clearing downloads keeps them in Recent: opening one fetches it again.")
                }
                Section("About") {
                    Link("Privacy Policy", destination: URL(string: "https://github.com/danleach-glitch/hashtag/blob/main/PRIVACY.md")!)
                        .tint(.primary)
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                    show("Acknowledgements", Documents.acknowledgements)
                    show("Third-Party Licences", Documents.licences)
                }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } } }
            .task { downloads = await RemoteDocs.cacheSize() }
        }
        .presentationDetents([.medium, .large])
    }

    private func show(_ title: String, _ url: URL) -> some View {
        Button(title) {
            dismiss()
            navigator.open(DocumentPlace(url: url))
        }
        .tint(.primary)
    }
}
