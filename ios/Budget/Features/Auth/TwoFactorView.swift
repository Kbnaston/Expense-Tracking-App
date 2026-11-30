import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers

struct TwoFactorView: View {
    @Environment(AuthService.self) private var auth
    @Environment(\.openURL) private var openURL

    private enum Step { case intro, scan(TwoFactorSetup), recovery([String]) }

    @State private var step: Step = .intro
    @State private var code = ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var errorMessage: String?

    private var isEnabled: Bool { auth.profile?.mfaEnabled ?? false }

    var body: some View {
        Form {
            switch step {
            case .recovery(let codes):
                recoverySection(codes)
            case .scan(let setup):
                scanSection(setup)
            case .intro:
                if isEnabled { disableSection } else { introSection }
            }
            if let errorMessage {
                Section { ErrorBanner(message: errorMessage) }
            }
        }
        .navigationTitle("Two-Factor Authentication")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(isWorking)
    }

    // MARK: Sections

    private var introSection: some View {
        Section {
            Label("Status: Off", systemImage: "shield.slash").foregroundStyle(Theme.warning)
            Text("Add a second step when signing in: a 6-digit code from an authenticator app such as Apple Passwords, Google Authenticator or 1Password. Even if someone learns your password, they can't get in.")
                .font(.callout)
            Button {
                run { step = .scan(try await auth.beginTwoFactorSetup()) }
            } label: {
                if isWorking { ProgressView() } else { Text("Set Up Two-Factor").bold() }
            }
            .disabled(isWorking)
        }
    }

    private func scanSection(_ setup: TwoFactorSetup) -> some View {
        Group {
            Section {
                if let image = Self.qrCode(setup.otpauthUrl) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 220)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .accessibilityLabel("QR code for your authenticator app")
                }
                if let url = URL(string: setup.otpauthUrl) {
                    Button("Open in Authenticator App") { openURL(url) }
                }
                LabeledContent("Setup key") {
                    Text(setup.secret.chunked(4))
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                }
                Button("Copy Setup Key") { SecureClipboard.copy(setup.secret) }
            } header: {
                Text("1. Add to your authenticator")
            } footer: {
                Text("Scan the code with another device, or tap Open to add it on this iPhone. The copied key clears from the clipboard after 2 minutes.")
            }
            Section("2. Enter the 6-digit code") {
                TextField("123456", text: $code)
                    .textContentType(.oneTimeCode)
                    .keyboardType(.numberPad)
                    .font(.title3.monospacedDigit())
                Button {
                    run {
                        let codes = try await auth.enableTwoFactor(code: code)
                        code = ""
                        step = .recovery(codes)
                    }
                } label: {
                    if isWorking { ProgressView() } else { Text("Verify and Turn On").bold() }
                }
                .disabled(code.count != 6 || isWorking)
            }
        }
    }

    private func recoverySection(_ codes: [String]) -> some View {
        Section {
            Label("Two-factor is on", systemImage: "checkmark.shield.fill").foregroundStyle(Theme.positive)
            Text("Save these recovery codes somewhere safe, like a password manager. Each code works once if you lose access to your authenticator.")
                .font(.callout)
            Text(codes.joined(separator: "\n"))
                .font(.body.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            Button("Copy Codes") { SecureClipboard.copy(codes.joined(separator: "\n")) }
            Button("I've Saved My Codes") { step = .intro }.bold()
        } header: {
            Text("Recovery codes")
        }
    }

    private var disableSection: some View {
        Group {
            Section {
                Label("Status: On", systemImage: "checkmark.shield.fill").foregroundStyle(Theme.positive)
                Text("You'll be asked for a code from your authenticator app when you sign in on a new device.")
                    .font(.callout)
            }
            Section {
                if usesPassword {
                    SecureField("Password", text: $password).textContentType(.password)
                }
                TextField("Authenticator or recovery code", text: $code)
                    .textContentType(.oneTimeCode)
                    .textInputAutocapitalization(.never)
                Button(usesPassword ? "Turn Off Two-Factor" : "Confirm with Google & Turn Off", role: .destructive) {
                    run {
                        try await auth.disableTwoFactor(proof: usesPassword ? .password(password) : .google, code: code)
                        password = ""
                        code = ""
                    }
                }
                .disabled((usesPassword && password.isEmpty) || code.count < 6 || isWorking)
            } header: {
                Text("Turn off")
            } footer: {
                Text(usesPassword
                     ? "Not recommended. Your account will be protected by your password only."
                     : "Not recommended. Your account will be protected by your Google account only.")
            }
        }
    }

    // MARK: Helpers

    private var usesPassword: Bool { auth.profile?.usesPassword ?? true }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        errorMessage = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do { try await action() } catch { errorMessage = error.localizedDescription }
        }
    }

    static func qrCode(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

/// Copies sensitive text that stays on this device (no Universal Clipboard) and expires.
enum SecureClipboard {
    static func copy(_ text: String, expiresIn seconds: TimeInterval = 120) {
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: text]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(seconds)]
        )
    }
}

private extension String {
    func chunked(_ size: Int) -> String {
        stride(from: 0, to: count, by: size).map { offset -> String in
            let start = index(startIndex, offsetBy: offset)
            let end = index(start, offsetBy: size, limitedBy: endIndex) ?? endIndex
            return String(self[start..<end])
        }
        .joined(separator: " ")
    }
}

struct DeleteAccountView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthService.self) private var auth
    private var usesPassword: Bool { auth.profile?.usesPassword ?? true }
    @State private var password = ""
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("This permanently deletes your Budget account, disconnects every linked bank at Plaid, and erases your account data from our servers. This can't be undone.")
                    Text("Budgets and transactions stored on this iPhone are not affected. You can erase them in Settings › Data.")
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
                if usesPassword {
                    Section("Confirm with your password") {
                        SecureField("Password", text: $password).textContentType(.password)
                    }
                } else {
                    Section {
                        Text("You'll be asked to sign in with Google to confirm it's you.")
                            .font(.callout)
                    }
                }
                if let errorMessage { Section { ErrorBanner(message: errorMessage) } }
                Section {
                    Button(role: .destructive) {
                        isWorking = true
                        errorMessage = nil
                        Task {
                            defer { isWorking = false }
                            do {
                                try await auth.deleteAccount(proof: usesPassword ? .password(password) : .google)
                                dismiss()
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    } label: {
                        HStack { Spacer(); if isWorking { ProgressView() } else { Text("Delete My Account").bold() }; Spacer() }
                    }
                    .disabled((usesPassword && password.isEmpty) || isWorking)
                }
            }
            .navigationTitle("Delete Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
