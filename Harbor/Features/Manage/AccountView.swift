import SwiftUI

/// Stremio account: sign in, see sync state, sign out.
struct AccountView: View {
    @Bindable private var account = StremioAccount.shared
    @State private var confirmSignOut = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if account.isSignedIn {
                    signedIn
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Sign in to Stremio")
                            .font(Studio.on ? .studio(Studio.titleSize, .semibold) : .display(28, weight: .medium)).foregroundStyle(Color.ink)
                        Text("Optional. Harbor works without an account; signing in brings what you already have in Stremio.")
                            .font(.subheadline).foregroundStyle(Color.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    StremioSignInForm()
                    SyncExplainer()
                }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.vertical, 20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .harborBackground()
        .tint(Color.accent)
        .navigationTitle("Stremio account")
        .navigationBarTitleDisplayMode(.inline)
        .animation(.harbor(0.3), value: account.isSignedIn)
        .confirmationDialog("Sign out of Stremio?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { account.signOut() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Syncing stops. The addons and library already on this device stay where they are.")
        }
    }

    @ViewBuilder
    private var signedIn: some View {
        HStack(spacing: 14) {
            Image(systemName: "person.crop.circle.badge.checkmark")
                .font(.system(size: Studio.on ? 30 : 40)).foregroundStyle(Studio.on ? Color.inkMuted : Color.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Signed in").font(Studio.on ? .studio(Studio.metaSize) : .footnote.weight(.semibold)).foregroundStyle(Color.inkSubtle)
                Text(account.email ?? "Stremio account")
                    .font(.headline).foregroundStyle(Color.ink)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .settingsPanel()
        .accessibilityElement(children: .combine)

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Last sync").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                    Group {
                        if account.isSyncing {
                            Text("Syncing now…")
                        } else if let last = account.lastSync {
                            Text(last, format: .relative(presentation: .named))
                        } else {
                            Text("Not synced yet")
                        }
                    }
                    .font(.footnote).foregroundStyle(Color.inkMuted)
                }
                Spacer()
                if account.isSyncing { ProgressView() }
            }
            if let error = account.lastError {
                StatusLine(kind: .failure, text: "The last sync failed: \(error) Check your connection and tap Sync now.")
            }
            Button {
                Task {
                    await account.sync()
                    if account.lastError == nil { Haptics.success() } else { Haptics.warn() }
                }
            } label: {
                Label("Sync now", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(AccentButtonStyle(quiet: true))
            .disabled(account.isSyncing)

            Divider().overlay(Color.edgeSoft)

            Toggle(isOn: $account.syncLibrary) {
                SettingLabel(title: "Sync library",
                             detail: "Mirrors your watchlist and watch progress with your Stremio account. Off keeps them on this device only.")
            }
            .onChange(of: account.syncLibrary) { _, on in
                if on { Task { await account.sync() } }
            }
        }
        .padding(16)
        .settingsPanel()

        SyncExplainer()

        if Studio.on {
            Button("Sign out", role: .destructive) { confirmSignOut = true }
                .buttonStyle(.studio(.danger, size: .large, fill: true))
        } else {
            Button(role: .destructive) { confirmSignOut = true } label: {
                Text("Sign out")
                    .font(.headline)
                    .foregroundStyle(Color.danger)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .harborCard()
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressScale)
        }
    }
}

/// What signing in does, in plain terms.
struct SyncExplainer: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            row("puzzlepiece.extension", "Addons are imported",
                "The addons on your Stremio account are added here. Addons you add in Harbor stay on this device.")
            row("bookmark", "Library is mirrored",
                "With Sync library on, your watchlist and where you left off go both ways.")
            row("lock", "Your password isn't kept",
                "It is sent to Stremio once, over HTTPS, to sign in. Harbor stores only the session key, in the Keychain.")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsPanel()
    }

    private func row(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Studio.on ? Color.inkMuted : Color.accent).frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                Text(detail).font(.footnote).foregroundStyle(Color.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Email and password form. The password lives only in this view's state and is cleared after the attempt.
struct StremioSignInForm: View {
    private enum Field { case email, password }

    var onSignedIn: (() -> Void)? = nil
    @State private var email = ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var error: String?
    @FocusState private var focus: Field?

    private var canSubmit: Bool {
        !isWorking && email.trimmingCharacters(in: .whitespaces).contains("@") && !password.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Email", text: $email)
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .focused($focus, equals: .email)
                .onSubmit { focus = .password }
                .settingsField()

            SecureField("Password", text: $password)
                .textContentType(.password)
                .submitLabel(.go)
                .focused($focus, equals: .password)
                .onSubmit { submit() }
                .settingsField()

            if let error { StatusLine(kind: .failure, text: error) }

            Button { submit() } label: {
                if isWorking {
                    HStack(spacing: 8) { ProgressView().tint(Color.onAccent); Text("Signing in…") }
                } else {
                    Text("Sign in")
                }
            }
            .buttonStyle(AccentButtonStyle())
            .disabled(!canSubmit)

            HStack(spacing: 4) {
                Text("No account?").foregroundStyle(Color.inkMuted)
                Link("Create one at stremio.com", destination: URL(string: "https://www.stremio.com/register")!)
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, minHeight: 32)
        }
        .onChange(of: email) { _, _ in error = nil }
        .onChange(of: password) { _, _ in if !isWorking { error = nil } }
    }

    private func submit() {
        guard canSubmit else { return }
        focus = nil
        isWorking = true
        error = nil
        let address = email.trimmingCharacters(in: .whitespaces)
        let secret = password
        Task {
            defer { isWorking = false }
            do {
                try await StremioAccount.shared.signIn(email: address, password: secret)
                password = ""
                Haptics.success()
                onSignedIn?()
            } catch {
                password = ""
                Haptics.warn()
                self.error = Self.message(for: error)
            }
        }
    }

    private static func message(for error: Error) -> String {
        if error is StremioAccount.APIError {
            let text = error.localizedDescription
            let lower = text.lowercased()
            if lower.contains("password") || lower.contains("passphrase") || lower.contains("user not found") || lower.contains("credentials") {
                return "Stremio didn't accept that email and password. Check both and try again. Accounts created with Facebook or Apple need a password set at stremio.com first."
            }
            return "Stremio said: \(text)"
        }
        return ManageError.describe(error)
    }
}
