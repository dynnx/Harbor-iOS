import SwiftUI

/// Top bar, centre transport and the bottom scrubber + actions row.
struct PlayerControls: View {
    let vm: PlayerViewModel
    let close: () -> Void

    var body: some View {
        ZStack {
            scrim
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                if vm.phase == .playing {
                    bottomBar
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 8)

            if vm.phase == .playing {
                // The scrub thumbnail needs the middle of the screen on a phone.
                transport
                    .opacity(vm.isScrubbing ? 0 : 1)
                    .allowsHitTesting(!vm.isScrubbing)
                    .animation(.easeOut(duration: 0.15), value: vm.isScrubbing)
            }
        }
    }

    private var scrim: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0.7), .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 130)
            Spacer(minLength: 0)
            LinearGradient(colors: [.black.opacity(0), .black.opacity(0.78)], startPoint: .top, endPoint: .bottom)
                .frame(height: 190)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Top

    private var topBar: some View {
        HStack(alignment: .center, spacing: 12) {
            PlayerIconButton(symbol: "xmark", label: "Close player", action: close)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 8) {
                    Text(vm.title)
                        .font(.display(18, weight: .semibold))
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                    if vm.isLive { LiveBadge() }
                    if vm.isHDR { TagBadge(text: "HDR") }
                }
                if let subtitle = vm.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.inkMuted)
                        .lineLimit(1)
                }
            }
            .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 8)

            if vm.phase == .playing {
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        if vm.canUsePiP {
                            PlayerIconButton(symbol: vm.pipActive ? "pip.exit" : "pip.enter",
                                             label: vm.pipActive ? "Leave picture in picture" : "Picture in picture",
                                             isOn: vm.pipActive) {
                                vm.togglePiP()
                                vm.scheduleHide()
                            }
                            .disabled(vm.pipStarting)
                        }
                        PlayerIconButton(symbol: vm.rotationLocked ? "lock.rotation" : "rotate.right",
                                         label: vm.rotationLocked ? "Unlock rotation" : "Lock rotation",
                                         isOn: vm.rotationLocked) {
                            vm.rotationLocked.toggle()
                            PlayerOrientation.setLocked(vm.rotationLocked)
                            vm.showToast(vm.rotationLocked ? "Rotation locked" : "Rotation unlocked")
                            vm.scheduleHide()
                        }
                        if vm.currentURL.scheme?.hasPrefix("http") == true {
                            CastButton(url: vm.currentURL, headers: vm.currentHeaders, title: vm.title,
                                       poster: vm.artwork, position: vm.position, isLive: vm.isLive,
                                       onCastStart: { vm.pause() },
                                       onCastEnd: { seconds in if !vm.isLive, seconds > 1 { vm.seek(to: seconds) } })
                        }
                        PlayerIconButton(symbol: "lock.open", label: "Lock controls") { vm.setLocked(true) }
                    }
                }
            }
        }
    }

    // MARK: Centre

    private var transport: some View {
        GlassEffectContainer(spacing: 40) {
            HStack(spacing: 44) {
                if vm.isLive {
                    if vm.channels.count > 1 {
                        PlayerIconButton(symbol: "chevron.up", label: "Previous channel", size: 54, iconSize: 22) {
                            vm.zap(by: -1)
                        }
                    }
                } else {
                    PlayerIconButton(symbol: seekSymbol(forward: false, step: vm.seekBackStep),
                                     label: "Back \(vm.seekBackStep) seconds", size: 54, iconSize: 24) {
                        vm.stepSeek(forward: false)
                    }
                    .disabled(!vm.canSeek)
                }

                Button {
                    vm.togglePlay()
                } label: {
                    ZStack {
                        if vm.showSpinner {
                            ProgressView().controlSize(.large).tint(.white)
                        } else {
                            Image(systemName: vm.hasEnded ? "arrow.counterclockwise"
                                  : (vm.isPaused ? "play.fill" : "pause.fill"))
                                .font(.system(size: 34, weight: .semibold))
                                .foregroundStyle(Color.ink)
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                    .frame(width: 76, height: 76)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .playerGlass(in: Circle(), interactive: true)
                .accessibilityLabel(vm.hasEnded ? "Replay" : (vm.isPaused ? "Play" : "Pause"))

                if vm.isLive {
                    if vm.channels.count > 1 {
                        PlayerIconButton(symbol: "chevron.down", label: "Next channel", size: 54, iconSize: 22) {
                            vm.zap(by: 1)
                        }
                    }
                } else {
                    PlayerIconButton(symbol: seekSymbol(forward: true, step: vm.seekStep),
                                     label: "Forward \(vm.seekStep) seconds", size: 54, iconSize: 24) {
                        vm.stepSeek(forward: true)
                    }
                    .disabled(!vm.canSeek)
                }
            }
        }
    }

    // MARK: Bottom

    private var bottomBar: some View {
        VStack(spacing: 4) {
            if vm.isLive {
                liveRow
            } else {
                if vm.duration > 0, !vm.hasEnded {
                    Text("Ends at \(Date().addingTimeInterval(max(vm.duration - vm.displayPosition, 0) / max(vm.speed, 0.1)).formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.inkMuted)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                HStack(spacing: 12) {
                    Text(vm.displayPosition.clockString)
                        .frame(minWidth: 46, alignment: .leading)
                        .accessibilityHidden(true)
                    PlayerScrubber(vm: vm)
                    Button {
                        vm.showsRemaining.toggle()
                        vm.scheduleHide()
                    } label: {
                        Text(vm.showsRemaining ? "-" + max(vm.duration - vm.displayPosition, 0).clockString
                             : vm.duration.clockString)
                            .frame(minWidth: 52, minHeight: 44, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(vm.showsRemaining ? "Time remaining" : "Total duration")
                    .accessibilityValue(vm.showsRemaining ? max(vm.duration - vm.position, 0).spokenDuration
                                        : vm.duration.spokenDuration)
                    .accessibilityHint("Switches between remaining and total time")
                }
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color.ink)
            }

            ViewThatFits(in: .horizontal) {
                actions(titles: true)
                actions(titles: false)
            }
        }
    }

    private var liveRow: some View {
        HStack(spacing: 10) {
            Spacer()
            if vm.isSeekable, vm.cachedUntil > vm.position {
                Text(String(format: "%.0f s buffered", vm.cachedUntil - vm.position))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.inkMuted)
            }
        }
        .frame(minHeight: 44)
    }

    private func actions(titles: Bool) -> some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                if !vm.isLive {
                    PlayerPillButton(symbol: "gauge.with.dots.needle.67percent",
                                     title: vm.speed == 1 ? "Speed" : vm.speed.speedString,
                                     showsTitle: titles || vm.speed != 1, value: vm.speed.speedString) {
                        vm.open(.speed)
                    }
                    .accessibilityLabel("Playback speed")
                }
                PlayerPillButton(symbol: "captions.bubble", title: titles ? "Audio & Subtitles" : "Tracks",
                                 showsTitle: titles) {
                    vm.open(.tracks)
                }
                .accessibilityLabel("Audio and subtitles")
                if !vm.sources.isEmpty {
                    PlayerPillButton(symbol: "square.stack.3d.up", title: "Sources", showsTitle: titles) {
                        vm.open(.sources)
                    }
                }
                if vm.isLive, vm.channels.count > 1 {
                    PlayerPillButton(symbol: "list.bullet", title: "Channels", showsTitle: titles) {
                        vm.open(.channels)
                    }
                }
                if vm.request.episodes.count > 1 {
                    PlayerPillButton(symbol: "list.number", title: "Episodes", showsTitle: titles) { vm.open(.episodes) }
                }
                if vm.hasNext {
                    PlayerPillButton(symbol: "forward.end.fill", title: "Next episode", showsTitle: titles) {
                        vm.playNext()
                    }
                    .disabled(vm.isLoadingNext)
                }
                Spacer(minLength: 0)
                PlayerPillButton(symbol: vm.aspect.symbol, title: vm.aspect.title, showsTitle: false,
                                 value: vm.aspect.title) {
                    vm.cycleAspect()
                    vm.scheduleHide()
                }
                .accessibilityLabel("Picture size")
                PlayerPillButton(symbol: "ellipsis", title: "More", showsTitle: false) { vm.open(.more) }
            }
        }
    }
}

struct LiveBadge: View {
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(Color.white).frame(width: 6, height: 6)
            Text("LIVE").font(.system(size: 11, weight: .heavy)).tracking(0.6)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.danger, in: Capsule())
        .accessibilityLabel("Live")
    }
}

struct TagBadge: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .heavy))
            .tracking(0.5)
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.ink.opacity(0.7), lineWidth: 1))
    }
}
