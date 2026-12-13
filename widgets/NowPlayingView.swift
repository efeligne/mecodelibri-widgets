import SwiftUI

struct NowPlayingView: View {
    let contrast: WallpaperContrast
    let settings: WidgetSettings

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var playback: NowPlayingStatus = .idle

    var body: some View {
        let usingGlass = settings.liquidGlass
        let color: Color = usingGlass ? .primary : (contrast.nowPlayingInk.isDark ? .black : .white)
        let edge: Color = contrast.nowPlayingInk.isDark ? .white : .black

        HStack(spacing: 14) {
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !playback.isPlaying || reduceMotion)) { timeline in
                equalizer(at: timeline.date, animated: playback.isPlaying && !reduceMotion)
            }
            .frame(width: 42, height: 28)
            .accessibilityLabel(playback.isPlaying ? "Playing" : "Not playing")

            VStack(alignment: .leading, spacing: 4) {
                Text(playback.title)
                    .font(.subheadline.weight(.semibold))
                if let details = playback.details {
                    Text(details)
                        .font(.caption)
                        .opacity(0.82)
                }
            }
            .fontDesign(.rounded)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(color)
        .shadow(color: usingGlass ? .clear : edge.opacity(0.85), radius: 1)
        .padding(.horizontal, 12)
        .frame(width: 475, height: 60)
        .glassEffect(usingGlass ? .regular : .identity, in: .rect(cornerRadius: 18))
        .task {
            await refreshPlayback()
        }
    }

    private func equalizer(at date: Date, animated: Bool) -> some View {
        let seconds = date.timeIntervalSinceReferenceDate
        return HStack(alignment: .center, spacing: 4) {
            ForEach(0..<5) { bar in
                let phase = Double(bar) * 1.6
                let strength = (sin(seconds * (4.8 + Double(bar) * 0.6) + phase) + 1) / 2
                let height = animated ? 6 + 21 * strength : (playback.isPlaying ? 10 + Double(bar % 3) * 5 : 4)
                Capsule()
                    .frame(width: 4, height: height)
                    .frame(height: 28, alignment: .bottom)
                    .opacity(playback.isPlaying ? 1 : 0.55)
            }
        }
        .accessibilityElement(children: .ignore)
    }

    private func refreshPlayback() async {
        while !Task.isCancelled {
            let status = await Task.detached(priority: .utility) { NowPlayingSource.read() }.value
            guard !Task.isCancelled else { return }
            playback = status
            try? await Task.sleep(for: .seconds(2))
        }
    }
}
