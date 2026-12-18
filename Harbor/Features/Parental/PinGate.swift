import SwiftUI

/// PIN entry: dots, a number pad, and Face ID when it's switched on. Calls `onUnlocked` once the PIN (or face) checks out.
struct PinEntryView: View {
    var reason: String
    var symbol: String = "lock.fill"
    /// Ask for Face ID / Touch ID as soon as the view appears.
    var autoBiometrics = true
    var onUnlocked: () -> Void

    @State private var pin = ""
    @State private var shake: CGFloat = 0
    @State private var message: String?
    @State private var now = Date()
    @State private var askedBiometrics = false
    @FocusState private var focused: Bool

    private var store: ParentalStore { .shared }

    var body: some View {
        let cooldown = cooldownRemaining
        VStack(spacing: 18) {
            if Studio.on {
                Image(systemName: symbol == "lock.fill" ? "lock" : symbol)
                    .font(.system(size: 28)).foregroundStyle(Color.inkMuted)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(Color.accent)
                    .frame(width: 72, height: 72)
                    .background(Color.accentSoft, in: Circle())
                    .accessibilityHidden(true)
            }

            VStack(spacing: 6) {
                Text(reason).font(Studio.on ? .studio(24, .semibold) : .display(24)).foregroundStyle(Color.ink).multilineTextAlignment(.center)
                Text(cooldown.map { "Too many tries. Wait \($0) seconds." } ?? message ?? "Enter your Harbor PIN")
                    .font(.subheadline)
                    .foregroundStyle(cooldown != nil || message != nil ? Color.danger : Color.inkMuted)
                    .multilineTextAlignment(.center)
            }

            PinDots(count: pin.count, length: max(store.pinLength, pin.count))
                .modifier(ShakeEffect(travel: shake))
                .contentShape(Rectangle())
                .onTapGesture { focused = true }
                .accessibilityLabel("PIN, \(pin.count) digits entered")

            // The real input: an invisible number-pad field the dots mirror.
            TextField("", text: $pin)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused($focused)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .disabled(cooldown != nil)
                .accessibilityHidden(true)
                .onChange(of: pin) { _, new in
                    let digits = String(new.filter { $0.isASCII && $0.isNumber }.prefix(ParentalStore.pinLengthRange.upperBound))
                    if digits != new { pin = digits; return }
                    if !digits.isEmpty { message = nil }
                    if digits.count == store.pinLength { submit() }
                }

            HStack(spacing: 12) {
                if store.canUseBiometrics {
                    if Studio.on {
                        biometricsButton.buttonStyle(.studio(.secondary, size: .large))
                    } else {
                        biometricsButton.buttonStyle(GlassPillStyle())
                    }
                }
                if pin.count >= ParentalStore.pinLengthRange.lowerBound, pin.count != store.pinLength {
                    if Studio.on {
                        Button("Unlock") { submit() }.buttonStyle(.studio(.primary, size: .large))
                    } else {
                        Button("Unlock") { submit() }
                            .buttonStyle(PrimaryPillStyle(tint: .accent, foreground: .onAccent))
                    }
                }
            }
            .frame(minHeight: 50)
        }
        .padding(28)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await autoUnlock() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await autoUnlock() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            askedBiometrics = false
            pin = ""
        }
        .task(id: store.blockedUntil) {
            // Tick while a cooldown is running so the countdown updates.
            while store.cooldownRemaining != nil {
                now = Date()
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            now = Date()
        }
    }

    private var biometricsButton: some View {
        Button {
            Task { await tryBiometrics() }
        } label: {
            Label(store.biometryName, systemImage: store.biometrySymbol)
        }
    }

    private var cooldownRemaining: Int? {
        _ = now
        return store.cooldownRemaining
    }

    /// Offers Face ID once per trip to the foreground (the system prompt itself bounces the app's active state,
    /// so this must not re-arm on every activation), then falls back to the keypad.
    private func autoUnlock() async {
        guard UIApplication.shared.applicationState == .active else { return }
        if autoBiometrics, store.canUseBiometrics, !askedBiometrics {
            askedBiometrics = true
            if await tryBiometrics() { return }
        }
        focused = true
    }

    private func submit() {
        guard !pin.isEmpty else { return }
        if store.unlock(pin: pin) {
            Haptics.success()
            focused = false
            onUnlocked()
        } else {
            Haptics.warn()
            pin = ""
            message = store.cooldownRemaining == nil ? "That PIN isn't right. Try again." : nil
            withAnimation(.linear(duration: 0.35)) { shake += 1 }
        }
    }

    @discardableResult
    private func tryBiometrics() async -> Bool {
        guard await store.unlockWithBiometrics(reason: reason) else { return false }
        Haptics.success()
        focused = false
        onUnlocked()
        return true
    }
}

struct PinDots: View {
    var count: Int
    var length: Int

    var body: some View {
        HStack(spacing: 14) {
            ForEach(0..<max(length, 1), id: \.self) { i in
                Circle()
                    .fill(i < count ? Color.accent : Studio.on ? Color.raised : Color.clear)
                    .overlay(Circle().strokeBorder(i < count ? Color.accent : Studio.on ? Color.clear : Color.edge, lineWidth: 1.5))
                    .frame(width: 14, height: 14)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 20)
        .animation(.harbor(0.15), value: count)
    }
}

private struct ShakeEffect: GeometryEffect {
    var travel: CGFloat
    var animatableData: CGFloat {
        get { travel }
        set { travel = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 9 * sin(travel * .pi * 4), y: 0))
    }
}

/// Replaces its content with PIN entry until the PIN is given. Open gates stay open until the app is backgrounded.
struct PinGate: ViewModifier {
    var reason: String
    var isActive: Bool

    private var store: ParentalStore { .shared }

    func body(content: Content) -> some View {
        if isActive, store.hasPin, !store.sessionUnlocked {
            PinEntryView(reason: reason) {}
                .harborBackground()
                .transition(.opacity)
        } else {
            content
        }
    }
}

/// Shows the lock screen in its own window above everything (sheets and the player included) while
/// `ParentalStore.isAppLocked`. Attach to the root view; the content itself is left alone.
struct AppLockGate: ViewModifier {
    private var store: ParentalStore { .shared }

    func body(content: Content) -> some View {
        content
            .onChange(of: store.isAppLocked, initial: true) { _, _ in AppLockWindow.shared.sync() }
    }
}

@MainActor
final class AppLockWindow {
    static let shared = AppLockWindow()
    private var window: UIWindow?

    func sync(retries: Int = 10) {
        if ParentalStore.shared.isAppLocked {
            guard window == nil else { return }
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
                // The scene isn't up yet (very early launch): try again shortly.
                if retries > 0 {
                    Task { try? await Task.sleep(for: .milliseconds(100)); self.sync(retries: retries - 1) }
                }
                return
            }
            let host = UIHostingController(rootView: AppLockScreen())
            host.view.backgroundColor = UIColor(Color.canvas)
            let w = UIWindow(windowScene: scene)
            w.windowLevel = .alert + 1
            w.overrideUserInterfaceStyle = .dark
            w.rootViewController = host
            w.makeKeyAndVisible()
            window = w
        } else if let w = window {
            window = nil
            let scene = w.windowScene
            UIView.animate(withDuration: 0.25, animations: { w.alpha = 0 }, completion: { _ in
                w.isHidden = true
                w.rootViewController = nil
            })
            scene?.windows.first { $0 !== w && !$0.isHidden && $0.windowLevel == .normal }?.makeKey()
        }
    }
}

private struct AppLockScreen: View {
    var body: some View {
        PinEntryView(reason: "Harbor is locked") {}
            .background(Color.canvas.ignoresSafeArea())
            .tint(Color.accent)
            .preferredColorScheme(.dark)
    }
}

extension View {
    /// Asks for the parental PIN before showing this view. Does nothing when no PIN is set or `when` is false.
    /// e.g. `SettingsView().pinGated("Unlock Settings", when: ParentalStore.shared.locksSettings)`
    func pinGated(_ reason: String, when isActive: Bool = true) -> some View {
        modifier(PinGate(reason: reason, isActive: isActive))
    }

    /// App lock: put this on the root view. The lock screen appears in its own window, above sheets and the player.
    func appLockGated() -> some View { modifier(AppLockGate()) }
}
