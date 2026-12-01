import SwiftData
import SwiftUI
import UIKit

struct DataSettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Environment(AuthService.self) private var auth
    @State private var shareItem: ShareItem?
    @State private var confirmErase = false
    @State private var confirmSample = false
    @State private var errorMessage: String?
    @State private var message: String?

    struct ShareItem: Identifiable {
        let url: URL
        var id: URL { url }
    }

    var body: some View {
        Form {
            Section {
                Button { export { try DataService.exportCSV(context) } } label: {
                    Label("Export transactions (CSV)", systemImage: "tablecells")
                }
                Button { export { try DataService.exportBackup(context) } } label: {
                    Label("Export full backup (JSON)", systemImage: "doc.badge.arrow.up")
                }
                if auth.isSignedIn {
                    Button {
                        export {
                            let data = try await auth.exportServerData()
                            return try DataService.write(data, name: "Account", ext: "json")
                        }
                    } label: {
                        Label("Download my account data", systemImage: "icloud.and.arrow.down")
                    }
                }
            } header: {
                Text("Export")
            } footer: {
                Text("Exports contain sensitive financial information. Only share them with people and apps you trust. CSV files open in Numbers, Excel and Google Sheets.")
            }

            Section {
                Button { confirmSample = true } label: {
                    Label("Load sample data", systemImage: "wand.and.stars")
                }
            } footer: {
                Text("Adds example accounts, transactions, bills and goals so you can explore the app.")
            }

            Section {
                Button(role: .destructive) { confirmErase = true } label: {
                    Label("Erase all data on this iPhone", systemImage: "trash")
                }
            } footer: {
                Text(auth.isSignedIn
                     ? "Deletes every transaction, budget, bill, goal and account on this iPhone, and the copy saved to your account, so your other devices are cleared too. To delete your account itself, use Settings › Account."
                     : "Deletes every transaction, budget, bill, goal and account stored on this iPhone. To delete your online account, use Settings › Account.")
            }

            if let message {
                Section { Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.positive) }
            }
        }
        .navigationTitle("Export & Data")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $shareItem, onDismiss: { DataService.clearExports() }) { item in
            ShareSheet(items: [item.url])
        }
        .confirmationDialog("Erase all data?", isPresented: $confirmErase, titleVisibility: .visible) {
            Button("Erase Everything", role: .destructive) { erase() }
        } message: {
            Text("This can't be undone. Consider exporting a backup first.")
        }
        .confirmationDialog("Load sample data?", isPresented: $confirmSample, titleVisibility: .visible) {
            Button("Load Sample Data") {
                SampleData.load(into: context, currency: settings.currencyCode)
                message = "Sample data added."
            }
        } message: {
            Text("Sample items are mixed in with your own. You can erase everything later.")
        }
        .alert("Couldn't complete that", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    /// Exports require the device owner (Face ID / Touch ID / passcode) when available.
    private func export(_ make: @escaping @MainActor () async throws -> URL) {
        Task {
            if BiometricAuthenticator.isAvailable {
                guard await BiometricAuthenticator.authenticate(reason: "Confirm to export your financial data.") else { return }
            }
            do { shareItem = ShareItem(url: try await make()) } catch { errorMessage = error.localizedDescription }
        }
    }

    private func erase() {
        Task {
            if BiometricAuthenticator.isAvailable {
                guard await BiometricAuthenticator.authenticate(reason: "Confirm to erase all data.") else { return }
            }
            do {
                try DataService.eraseAll(context)
                message = "All data on this iPhone was erased."
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
