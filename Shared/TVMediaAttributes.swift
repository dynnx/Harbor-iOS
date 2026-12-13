import Foundation
import NowPlaying

/// What the app hands the system for the lock screen: which TV, and what it was playing at the last look.
/// The token stays in the keychain.
@available(iOS 27.0, *)
struct TVMediaAttributes: RemoteMediaSessionAttributes {
    /// The TV's id, so the next episode stays in the same lock screen player.
    var id: String
    var tvName: String
    var state: TVRemoteState
}
