import Foundation
import Network
import Observation

/// Whether Harbor should live off what is saved on the device: there is no connection, or the user said so.
@MainActor
@Observable
final class OfflineMode {
    static let shared = OfflineMode()
    private static let key = "offline.forced"

    private(set) var hasConnection = true
    /// Switched on by hand, for a plane's Wi-Fi that leads nowhere or to save mobile data.
    var isForced: Bool {
        didSet { UserDefaults.standard.set(isForced, forKey: Self.key) }
    }
    var isOn: Bool { isForced || !hasConnection }

    /// What the system says this instant, without waiting out a short drop: for work that would only fail.
    @ObservationIgnored private(set) var canFetch = true
    var allowsFetching: Bool { !isForced && canFetch }

    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var losing: Task<Void, Never>?
    @ObservationIgnored private var heard = false

    private init() {
        isForced = UserDefaults.standard.bool(forKey: Self.key)
        #if DEBUG
        // `-debugOffline YES`: a simulator shares the Mac's connection, so it can't lose its own.
        if UserDefaults.standard.bool(forKey: "debugOffline") { hasConnection = false; canFetch = false; return }
        #endif
        monitor.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            Task { @MainActor in self?.changed(up) }
        }
        monitor.start(queue: DispatchQueue(label: "harbor.offline.path"))
    }

    private func changed(_ up: Bool) {
        canFetch = up
        losing?.cancel()
        losing = nil
        defer { heard = true }
        guard !up else { hasConnection = true; return }
        // At launch the answer counts at once; later, moving from Wi-Fi to mobile data drops out for a moment.
        guard heard else { hasConnection = false; return }
        losing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.hasConnection = false }
        }
    }
}
