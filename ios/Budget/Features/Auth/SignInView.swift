import SwiftUI

struct SignInView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthService.self) private var auth

    private enum Mode: String, CaseIterable { case signIn = "Sign In", register = "Create Account" }
    private enum Field { case email, password, confirm, code }

    @State private var mode: Mode = .signIn
    @State private var email = ""
    @State private var password = ""
    @State private var confirm = ""
    @State private var code = ""
    @State private var mfaToken: String?
    @State private var isWorking = false
    @State private var errorMessage: String?
    @FocusState private var focus: Field?

    private var emailValid: Bool {
        email.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) != nil
    }

    private var canSubmit: Bool {
        if mfaToken != nil { return code.count >= 6 }
        if mode == .register { return emailValid && password.count >= 12 && password == confirm }
        return emailValid && !password.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                if mfaToken == nil {
                    Section {
                        Picker("Mode", selection: $mode) {
                            ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) }
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(Color.clear)
                    }
                    Section {
                        Button(action: signInWithGoogle) {
                            HStack(spacing: 10) {
                                Spacer()
                                Image(systemName: "g.circle.fill")
                                    .font(.title3)
                                    .accessibilityHidden(true)
                                Text("Continue with Google").bold()
                                Spacer()
                            }
                        }
                        .disabled(isWorking)
                    } footer: {
                        Text("Or use your email and password below.")
                    }
                    Section {
                        TextField("Email", text: $email)
                            .textContentType(.username)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .email)
                        SecureField("Password", text: $password)
                            .textContentType(mode == .register ? .newPassword : .password)
                            .focused($focus, equals: .password)
                        if mode == .register {
                            SecureField("Confirm password", text: $confirm)
                                .textContentType(.newPassword)
                                .focused($focus, equals: .confirm)
                        }
                    } footer: {
                        if mode == .register {
                            VStack(alignment: .leading, spacing: 4) {
                                PasswordRule(met: password.count >= 12, text: "At least 12 characters")
                                PasswordRule(met: !confirm.isEmpty && password == confirm, text: "Passwords match")
                                Text("Tip: a passphrase of 4+ random words is strong and easy to remember.")
                            }
                        } else {
                            Text("Your budgets, transactions and goals are saved to your account, encrypted, so you can use them on your other devices.")
                        }
                    }
                } else {
                    Section {
                        TextField("6-digit code or recovery code", text: $code)
                            .textContentType(.oneTimeCode)
                            .keyboardType(.asciiCapable)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .code)
                    } header: {
                        Text("Two-factor authentication")
                    } footer: {
                        Text("Enter the code from your authenticator app. Lost your device? Use one of your recovery codes.")
                    }
                }

                if let errorMessage {
                    Section { ErrorBanner(message: errorMessage) }
                }

                Section {
                    Button(action: submit) {
                        HStack {
                            Spacer()
                            if isWorking { ProgressView() } else { Text(mfaToken != nil ? "Verify" : mode.rawValue).bold() }
                            Spacer()
                        }
                    }
                    .disabled(!canSubmit || isWorking)
                } footer: {
                    if mode == .register && mfaToken == nil {
                        Text("By creating an account you agree to the Terms of Service and Privacy Policy.")
                    }
                }
            }
            .navigationTitle(mfaToken != nil ? "Verify It's You" : mode.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onChange(of: mode) { errorMessage = nil }
            .onAppear { focus = .email }
            .interactiveDismissDisabled(isWorking)
        }
    }

    private func submit() {
        errorMessage = nil
        isWorking = true
        let cleanEmail = email.trimmingCharacters(in: .whitespaces).lowercased()
        Task {
            defer { isWorking = false }
            do {
                if let mfaToken {
                    try await auth.verifySecondFactor(mfaToken: mfaToken, code: code.trimmingCharacters(in: .whitespaces))
                    finish()
                } else if mode == .register {
                    try await auth.register(email: cleanEmail, password: password)
                    finish()
                } else {
                    switch try await auth.login(email: cleanEmail, password: password) {
                    case .signedIn:
                        finish()
                    case .needsSecondFactor(let token):
                        mfaToken = token
                        focus = .code
                    }
                }
            } catch {
                errorMessage = error.localizedDescription
                code = ""
            }
        }
    }

    private func signInWithGoogle() {
        errorMessage = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                switch try await auth.signInWithGoogle() {
                case .signedIn:
                    finish()
                case .needsSecondFactor(let token):
                    mfaToken = token
                    focus = .code
                }
            } catch GoogleSignInFlowError.cancelled {
                // The user closed Google's screen; nothing to report.
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func finish() {
        password = ""
        confirm = ""
        dismiss()
    }
}

private struct PasswordRule: View {
    let met: Bool
    let text: String
    var body: some View {
        Label(text, systemImage: met ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(met ? Theme.positive : .secondary)
    }
}
