import Foundation
import Observation

/// Sends what the viewer plays on this phone to the paired TV instead, while the switch in the remote is on and the TV
/// answers. Also the extras only some TVs have: opening a title's page, a channel, and giving up on a search for sources.
@Observable
@MainActor
final class TVRemoteCasting {
    static let shared = TVRemoteCasting()

    /// Play buttons play on the TV.
    var isOn: Bool { didSet { UserDefaults.standard.set(isOn, forKey: Self.key) } }
    private static let key = "tvRemotePlaysOnTV"

    private struct Title { var type, id, name: String; var poster: String? }
    /// What was last sent to the TV, for choosing its source there when none could be picked automatically.
    private var last: Title?

    private var store: TVRemoteStore { .shared }

    private init() { isOn = UserDefaults.standard.bool(forKey: Self.key) }

    /// The TV that Play buttons go to right now. Nil while it is off or can't be reached, so Play then works here.
    var tv: TVRemoteTarget? { isOn && store.connected ? store.target : nil }

    func can(_ extra: String) -> Bool { store.connected && store.state?.can?.contains(extra) == true }

    func noteSent(type: String, id: String, name: String, poster: String?) { last = Title(type: type, id: id, name: name, poster: poster) }

    /// Opens the page of the title that found no source, so one can be picked with the remote.
    var canChooseSource: Bool { last != nil && can("show") }
    func chooseSource() {
        guard let last else { return }
        run { try await $0.show(type: last.type, id: last.id, name: last.name, poster: last.poster) }
    }

    func show(_ meta: MetaItem) { run { try await $0.show(type: meta.type, id: meta.id, name: meta.name, poster: meta.poster) } }

    /// Goes up with everything sent to the TV, so the app can bring up the remote.
    private(set) var sent = 0

    func play(_ route: StreamRoute) {
        sent += 1
        store.play(meta: route.meta, video: route.video)
    }

    /// True when the channel went to the TV, which looks it up among its own.
    func play(_ channel: LiveChannel) -> Bool {
        guard tv != nil, can("channel") else { return false }
        sent += 1
        last = nil
        run { try await $0.openChannel(name: channel.name, guideID: channel.tvgID) }
        return true
    }

    func cancelOpening() { run { _ = try await $0.command("cancel") } }
    func hold(_ key: String, down: Bool) { run { _ = try await $0.command(down ? "hold" : "release", id: key) } }

    private func run(_ work: @escaping (TVRemoteAPI) async throws -> Void) {
        guard let target = store.target else { return }
        store.errorMessage = nil
        Task {
            do { try await work(TVRemoteAPI(target)) } catch { store.errorMessage = error.localizedDescription }
        }
    }
}
