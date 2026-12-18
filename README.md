<div align="center">

<img src="docs/images/icon.png" width="110" alt="Harbor icon">

# Harbor for iPhone and iPad

Movies, shows, anime, manga, books, sports and live TV from the Stremio addons you choose, in a native app.

[**Install**](#install) · [**Harbor for Apple TV**](https://github.com/dynnx/HarborTV) · [**Harbor for Google TV**](https://github.com/dynnx/HarborGoogleTV) · [**Harbor Plus for Mac**](https://github.com/dynnx/HarborMac) · [**Harbor Server**](https://github.com/dynnx/HarborServer)

<img src="docs/images/home.jpg" width="23%" alt="Home"> <img src="docs/images/discover.jpg" width="23%" alt="Discover"> <img src="docs/images/manga.jpg" width="23%" alt="Manga"> <img src="docs/images/detail.jpg" width="23%" alt="A movie page">

</div>

> [!NOTE]
> This is an unofficial port of [Harbor](https://github.com/HarborCommunity/Harbor), the desktop app. Please report problems with the iPhone app [here](https://github.com/dynnx/Harbor-iOS/issues), not there.

## The Harbor apps

| Device | App | Get it |
| --- | --- | --- |
| iPhone, iPad | **Harbor for iPhone and iPad** (you are here) | [Install](#install) |
| Mac | [Harbor Plus for Mac](https://github.com/dynnx/HarborMac) | [Install](https://github.com/dynnx/HarborMac#install) |
| Apple TV | [Harbor for Apple TV](https://github.com/dynnx/HarborTV) | [Install](https://github.com/dynnx/HarborTV#install) |
| Google TV, Android TV | [Harbor for Google TV](https://github.com/dynnx/HarborGoogleTV) | [Install](https://github.com/dynnx/HarborGoogleTV#install) |
| Any browser, from your own computer | [Harbor Server](https://github.com/dynnx/HarborServer) | [Install](https://github.com/dynnx/HarborServer#install) |
| Windows, Linux | [Harbor](https://github.com/HarborCommunity/Harbor), the original | [Releases](https://github.com/HarborCommunity/Harbor/releases) |

Have Harbor on a TV too? Your iPhone becomes the [remote for it](#use-it-as-your-tv-remote).

## Install

You need iOS or iPadOS 26 or newer. Harbor isn't on the App Store, so pick one of these:

| | You need | Best if |
| --- | --- | --- |
| [**A. AltStore**](#a-altstore) | A Mac or PC, once | You want updates on the phone |
| [**B. Sideloadly**](#b-sideloadly) | A Mac or PC, and a cable | You want it quick |
| [**C. One command**](#c-one-command-on-a-mac) | A Mac with Xcode 27 | You have a Mac with Xcode anyway |

A free Apple account is enough for all three. Apple makes apps signed with a free account stop opening after 7 days. AltStore can renew Harbor for you; with the others, install it again and your data stays.

### A. AltStore

1. Set up [AltStore Classic](https://faq.altstore.io) on your iPhone.
2. On the iPhone, open **[Add Harbor to AltStore](https://altstore.io/source/raw.githubusercontent.com/dynnx/Harbor-iOS/main/altstore.json)**.
3. Tap **Free** next to Harbor.

Using SideStore? Add this source by hand:

```
https://raw.githubusercontent.com/dynnx/Harbor-iOS/main/altstore.json
```

Want betas? They come first and more often. Add this source instead (it has the public versions too):

```
https://raw.githubusercontent.com/dynnx/Harbor-iOS/main/altstore-beta.json
```

With either source, AltStore and SideStore update Harbor in the background. Harbor also checks GitHub itself: pick **Public** or **Beta** in **Settings > Updates**.

### B. Sideloadly

1. Download **[Harbor-iOS.ipa](https://github.com/dynnx/Harbor-iOS/releases/latest/download/Harbor-iOS.ipa)**.
2. Install [Sideloadly](https://sideloadly.io) on your computer and connect the iPhone with a cable.
3. Drag the file into Sideloadly, enter your Apple account and press **Start**.
4. On the iPhone, trust yourself in **Settings > General > VPN & Device Management**, and turn on **Settings > Privacy & Security > Developer Mode**.

### C. One command, on a Mac

Sign in to Xcode once (**Xcode > Settings > Accounts**), connect the iPhone, then paste this in Terminal:

```bash
git clone https://github.com/dynnx/Harbor-iOS.git && cd Harbor-iOS && ./install.sh
```

It finds your iPhone, signs Harbor with your account, installs it and opens it. To update later, run `git pull && ./install.sh` in the same folder.

## First five minutes

Every step is optional.

1. **Sign in to Stremio** to bring your addons and library, or add addons by link under the puzzle piece.
2. **Add a free [TMDB key](https://www.themoviedb.org/settings/api)** in Settings for more rows and better artwork.
3. **Link a debrid service** (Real-Debrid, AllDebrid, Premiumize, Debrid-Link or TorBox) if your addons return torrents. Harbor has no torrent engine of its own.

## What's inside

- **Player:** mpv, so nearly every format plays. Picture in picture, skip intro, subtitles and gestures.
- **Discover:** genres, awards, a swipeable queue and Surprise Me.
- **Manga:** MangaDex, your own Suwayomi server, or Seanime manga extensions you add by link.
- **Books:** one library over free sources such as Project Gutenberg and the Internet Archive, plus audiobooks and your own book servers.
- **Live TV:** your M3U or Xtream playlists with a programme guide and multiview, and free channel lists you can choose to add.
- **Sports:** live scores, game and team pages and esports, for the teams and sports you pick, with a widget and Lock Screen scores.
- **Offline:** download movies, episodes and manga. Without a connection, Harbor shows what's saved. Only direct video files can be downloaded, such as debrid links.
- **Casting** to AirPlay, Chromecast, Roku, DLNA and other Harbor apps, from one list.
- **The same on every device:** sign in with GitHub and your profiles, themes, teams and settings follow you. With a passphrase only you know, keys, sign-ins, addons and extensions come along too, encrypted.
- **Together:** watch in sync with friends.
- **Your servers and lists:** Plex, Jellyfin, Emby, Trakt, Simkl, AniList and MyAnimeList.
- **Language learning:** [Subling](https://github.com/dynnx/Subling)'s dual subtitles and word look-up, off until you turn it on.

## Use it as your TV remote

1. Install [Harbor for Apple TV](https://github.com/dynnx/HarborTV) or [Harbor for Google TV](https://github.com/dynnx/HarborGoogleTV) and open it.
2. On the iPhone, on the same Wi-Fi, open Harbor's **Settings > TV remote** and choose your TV.
3. Type the code the TV shows. You only do this once.

The remote moves around Harbor, types in Search and controls what is playing. Harbor has to be open on the TV.

While Harbor plays on an Apple TV, the iPhone shows it on the Lock Screen and in Control Center by itself, with pause, skip and the progress bar, because the Apple TV app reports what it plays to the system. Harbor on the phone doesn't need to be open for that.

## If something goes wrong

| What you see | What to do |
| --- | --- |
| "Untrusted Developer" | Settings > General > VPN & Device Management, tap your account, Trust |
| Harbor won't open after a week | The free signature ran out. Refresh it in AltStore, or install again |
| "Developer Mode required" | Settings > Privacy & Security > Developer Mode |
| A title has no streams | Add an addon that has it. Harbor comes without any sources |
| `install.sh` stops | It says what to fix. The full log is in `build/install.log` |

Still stuck? [Open an issue](https://github.com/dynnx/Harbor-iOS/issues).

## For developers

Open `Harbor.xcodeproj` in Xcode 27 and choose your team under Signing & Capabilities. Use a bundle identifier of your own there, or let `./install.sh` set both up. The player downloads by itself.

- `project.yml` is the source of the Xcode project. After adding files, run `xcodegen generate`.
- `scripts/make-ipa.sh` builds the unsigned `.ipa` for a release.
- `PlayerHarness` is a small app for testing the player on its own.

## Credits and license

[MIT](LICENSE). The design, name and many ideas come from [Harbor](https://github.com/HarborCommunity/Harbor) and its contributors. Playback is [mpv](https://mpv.io) and FFmpeg through [MPVKit](https://github.com/mpvkit/MPVKit) (LGPL). See [THIRD_PARTY.md](THIRD_PARTY.md).

Harbor hosts no media and comes with no content addons. Use it with media you have the right to watch. It is not affiliated with Stremio.
