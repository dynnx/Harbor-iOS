import SwiftUI

extension SponsorBlock {
    static let settingKey = "sponsorBlock"
    /// On unless this profile turned it off.
    static var isOn: Bool { ProfileSpace.current.defaults.object(forKey: settingKey) as? Bool ?? true }
}

/// Settings → Playback: the switch for SponsorBlock and the credit its licence asks for.
struct SponsorBlockSettingsSection: View {
    @State private var isOn = SponsorBlock.isOn

    var body: some View {
        Section {
            SettingToggle(title: "Skip sponsors in YouTube videos",
                          detail: "Jumps past sponsor spots, self-promotion and like-and-subscribe reminders. Off means nothing is looked up.",
                          isOn: $isOn)
                .onChange(of: isOn) { _, on in ProfileSpace.current.defaults.set(on, forKey: SponsorBlock.settingKey) }
            Link(destination: URL(string: "https://sponsor.ajay.app")!) {
                SettingLabel(title: "sponsor.ajay.app", detail: "The people and data behind it")
            }
        } header: {
            SettingsHeader("SponsorBlock")
        } footer: {
            Text(SponsorBlock.credit + " Only the first 4 characters of a scrambled video id are sent, so it can't tell what you watch.")
        }
        .harborRows()
    }
}
