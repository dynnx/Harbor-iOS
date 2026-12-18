import SwiftUI

/// Settings → Parental controls & app lock.
struct ParentalSettingsView: View {
    @State private var showSetup = false
    @State private var confirmRemove = false
    @State private var biometricsFailed = false

    private var store: ParentalStore { .shared }

    var body: some View {
        @Bindable var store = store
        Form {
            if store.hasPin {
                Section {
                    SettingToggle(title: "Lock Harbor",
                                  detail: "Asks for the PIN when Harbor opens and each time it comes back from the background.",
                                  isOn: $store.lockOnLaunchEnabled)
                    SettingToggle(title: "Lock Settings",
                                  detail: "Asks for the PIN before Settings opens, so limits can't be switched off.",
                                  isOn: $store.lockSettingsEnabled)
                    if store.availableBiometry != .none {
                        SettingToggle(title: "Unlock with \(store.biometryName)",
                                      detail: "Anyone whose face or fingerprint unlocks this device can skip the PIN.",
                                      isOn: biometricsBinding)
                        if biometricsFailed {
                            StatusLine(kind: .failure, text: "\(store.biometryName) didn't confirm, so it stays off. Check that Harbor is allowed to use it in the Settings app.")
                        }
                    }
                } header: {
                    SettingsHeader("Locks")
                }
                .harborRows()

                Section {
                    SettingToggle(title: "Lock adult content",
                                  detail: "Keeps adult titles and addons hidden, even if Hide adult content is switched off.",
                                  isOn: $store.lockAdultEnabled)
                    SettingToggle(title: "Hide Live TV",
                                  detail: "Removes Live TV from Discover.",
                                  isOn: $store.hideLiveTVEnabled)
                    SettingToggle(title: "Hide anime and manga",
                                  detail: "Removes the Manga tab, and anime rows and categories, from browsing.",
                                  isOn: $store.hideAnimeEnabled)
                } header: {
                    SettingsHeader("Content")
                }
                .harborRows()

                Section {
                    Button { showSetup = true } label: { SettingLabel(title: "Change PIN") }
                    Button {
                        Haptics.tap()
                        store.lockNow()
                    } label: {
                        SettingLabel(title: "Lock now",
                                     detail: store.lockOnLaunchEnabled ? "Locks Harbor straight away." : "Asks for the PIN again the next time something locked is opened.")
                    }
                    Button(role: .destructive) { confirmRemove = true } label: {
                        Text("Remove PIN").foregroundStyle(Color.danger)
                    }
                } header: {
                    SettingsHeader("PIN")
                } footer: {
                    Text("The PIN is kept on this device only, as a scrambled check value in the Keychain. If you forget it, deleting and reinstalling Harbor is the only way to reset it.")
                }
                .harborRows()
            } else {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        if !Studio.on {
                            Image(systemName: "lock.shield")
                                .font(.system(size: 30)).foregroundStyle(Color.accent).accessibilityHidden(true)
                        }
                        Text("Set a PIN to lock Harbor").font(Studio.on ? .studio(Studio.sectionSize, .semibold) : .headline).foregroundStyle(Color.ink)
                        Text("With a PIN you can lock the whole app, keep Settings closed, keep adult content hidden, and remove Live TV, anime or manga from browsing.")
                            .font(Studio.on ? .studio(Studio.labelSize) : .subheadline).foregroundStyle(Color.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Set a PIN") { showSetup = true }
                            .buttonStyle(AccentButtonStyle())
                    }
                    .padding(.vertical, 8)
                }
                .harborRows()
            }
        }
        .formStyle(.grouped)
        .harborList()
        .navigationTitle("Parental controls")
        .navigationBarTitleDisplayMode(.inline)
        .pinGated("Parental controls")
        .sheet(isPresented: $showSetup) { PinSetupSheet(isChange: store.hasPin) }
        .confirmationDialog("Remove the PIN?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove PIN", role: .destructive) {
                withAnimation(.harbor()) { store.removePin() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every lock and hidden section switches off until you set a new PIN.")
        }
    }

    /// Switching Face ID on asks for it once first, so a device that can't do it doesn't end up enabled.
    private var biometricsBinding: Binding<Bool> {
        Binding(get: { store.biometricsEnabled }, set: { on in
            biometricsFailed = false
            guard on else { store.biometricsEnabled = false; return }
            Task {
                if await store.confirmBiometrics(reason: "Use \(store.biometryName) to unlock Harbor") {
                    store.biometricsEnabled = true
                } else {
                    biometricsFailed = true
                }
            }
        })
    }
}

/// Choose a PIN, then type it again.
struct PinSetupSheet: View {
    var isChange = false
    /// For a PIN that is kept somewhere else than the parental controls.
    var onSave: ((String) -> Void)? = nil

    @State private var first = ""
    @State private var second = ""
    @State private var confirming = false
    @State private var error: String?
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    private var current: Binding<String> { confirming ? $second : $first }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Text(confirming ? "Type it once more" : (isChange ? "Choose a new PIN" : "Choose a PIN"))
                    .font(Studio.on ? .studio(24, .semibold) : .display(24)).foregroundStyle(Color.ink)
                Text(error ?? (confirming ? "Enter the same PIN to confirm." : "4 to 8 digits. Pick something a child won't guess."))
                    .font(.subheadline).foregroundStyle(error == nil ? Color.inkMuted : Color.danger)
                    .multilineTextAlignment(.center)

                PinDots(count: current.wrappedValue.count, length: max(4, confirming ? first.count : first.count + (first.count < 8 ? 1 : 0)))
                    .contentShape(Rectangle())
                    .onTapGesture { focused = true }
                    .accessibilityLabel("PIN, \(current.wrappedValue.count) digits entered")

                TextField("", text: current)
                    .keyboardType(.numberPad)
                    .focused($focused)
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .accessibilityHidden(true)
                    .onChange(of: current.wrappedValue) { _, new in
                        let digits = String(new.filter { $0.isASCII && $0.isNumber }.prefix(ParentalStore.pinLengthRange.upperBound))
                        if digits != new { current.wrappedValue = digits; return }
                        if !digits.isEmpty { error = nil }
                        if confirming, digits.count == first.count { save() }
                    }

                if !confirming {
                    Button("Continue") {
                        withAnimation(.harbor()) { confirming = true }
                    }
                    .buttonStyle(AccentButtonStyle())
                    .disabled(!ParentalStore.isValidPin(first))
                    .frame(maxWidth: 320)
                }
                Spacer(minLength: 0)
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .harborBackground()
            .navigationTitle(isChange ? "Change PIN" : "Set a PIN")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear { focused = true }
        }
        .tint(Color.accent)
        .presentationDetents([.large])
    }

    private func save() {
        guard second == first else {
            Haptics.warn()
            error = "Those didn't match. Start again."
            first = ""; second = ""
            withAnimation(.harbor()) { confirming = false }
            return
        }
        if let onSave {
            onSave(first)
            Haptics.success()
            dismiss()
        } else if ParentalStore.shared.setPin(first) {
            Haptics.success()
            dismiss()
        } else {
            Haptics.warn()
            error = "Harbor couldn't save the PIN to the Keychain. Try again."
            first = ""; second = ""
            confirming = false
        }
    }
}
