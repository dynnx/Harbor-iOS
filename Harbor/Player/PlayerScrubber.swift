import SwiftUI

/// The seek bar: buffered range, chapter ticks, skip-segment shading, a thumb that grows under the
/// finger and a time bubble while scrubbing.
struct PlayerScrubber: View {
    let vm: PlayerViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let hitHeight: CGFloat = 44

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let duration = max(vm.duration, 0.001)
            let fraction = min(max(vm.displayPosition / duration, 0), 1)
            let buffered = min(max(vm.cachedUntil / duration, fraction), 1)
            let trackHeight: CGFloat = vm.isScrubbing ? (Studio.on ? 6 : 8) : (Studio.on ? 3 : 4)
            let thumb: CGFloat = vm.isScrubbing ? (Studio.on ? 18 : 22) : (Studio.on ? 10 : 12)

            ZStack(alignment: .leading) {
                // Track
                Capsule().fill(Color.white.opacity(0.22))
                    .frame(height: trackHeight)
                Capsule().fill(Color.white.opacity(0.38))
                    .frame(width: width * buffered, height: trackHeight)
                // Skip segments
                ForEach(vm.segments) { segment in
                    let start = min(max(segment.start / duration, 0), 1)
                    let end = min(max(segment.end / duration, 0), 1)
                    Capsule().fill(Studio.on ? Color.white.opacity(0.45) : Color.harborGold.opacity(0.85))
                        .frame(width: max((end - start) * width, 3), height: trackHeight)
                        .offset(x: start * width)
                }
                // Played
                Capsule().fill(Color.accent)
                    .frame(width: max(width * fraction, 0), height: trackHeight)
                // Chapter ticks
                ForEach(vm.chapters.filter { $0.time > 1 && $0.time < duration - 1 }) { chapter in
                    Rectangle().fill(Color.black.opacity(0.55))
                        .frame(width: 2, height: trackHeight)
                        .offset(x: chapter.time / duration * width - 1)
                }
                // Thumb
                Circle().fill(Color.white)
                    .frame(width: thumb, height: thumb)
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                    .offset(x: fraction * width - thumb / 2)
            }
            .frame(height: hitHeight)
            .overlay(alignment: .topLeading) {
                if vm.isScrubbing {
                    let margin: CGFloat = vm.scrubPreview == nil ? 44 : 96
                    // A zero-size anchor above the thumb; the bubble grows upwards from it, however
                    // tall the thumbnail makes it.
                    Color.clear
                        .frame(width: 0, height: 0)
                        .overlay(alignment: .bottom) { bubble.fixedSize() }
                        .offset(x: min(max(fraction * width, margin), max(width - margin, margin)), y: 3)
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottom)))
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !vm.isScrubbing { vm.beginScrub() }
                        vm.scrub(to: Double(min(max(value.location.x / width, 0), 1)) * vm.duration)
                    }
                    .onEnded { _ in vm.endScrub() }
            )
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8), value: vm.isScrubbing)
        }
        .frame(height: hitHeight)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(vm.position.spokenDuration) of \(vm.duration.spokenDuration)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: vm.seek(by: Double(vm.seekStep))
            case .decrement: vm.seek(by: -Double(vm.seekBackStep))
            @unknown default: break
            }
        }
    }

    private var bubble: some View {
        VStack(spacing: 1) {
            if let preview = vm.scrubPreview {
                SeekPreviewThumbnail(image: preview)
                    .padding(.bottom, 5)
                    .transition(.opacity)
            }
            Text(vm.scrubPosition.clockString)
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
            if let chapter = vm.chapters.last(where: { $0.time <= vm.scrubPosition + 0.01 }) {
                Text(chapter.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.inkMuted)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(Color.ink)
        .padding(.horizontal, vm.scrubPreview == nil ? 12 : 6)
        .padding(.vertical, 6)
        .playerGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }
}

extension Double {
    /// "1 hour 2 minutes 3 seconds" for VoiceOver.
    var spokenDuration: String {
        guard isFinite, self >= 0 else { return "0 seconds" }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .full
        return formatter.string(from: self.rounded()) ?? "0 seconds"
    }
}
