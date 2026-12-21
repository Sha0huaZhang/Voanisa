import AppKit
import SwiftUI

/// Bridges Voanisa's playback model into the shared lyrics page.
struct LyricsSheetHost: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var controller: LyricsController
    @ObservedObject private var player: PlaybackEngine
    @ObservedObject private var library: LibraryController
    @State private var artwork: NSImage?

    init(model: AppModel) {
        self.model = model
        _controller = ObservedObject(wrappedValue: model.lyrics)
        _player = ObservedObject(wrappedValue: model.player)
        _library = ObservedObject(wrappedValue: model.library)
    }

    private var currentTrack: Track? {
        library.track(id: player.currentTrackID)
    }

    private var lyricsTrack: LyricsTrack? {
        currentTrack.map(model.lyricsTrack(for:))
    }

    private var cacheKey: String? {
        currentTrack.map(model.lyricsCacheKey(for:))
    }

    private var duration: Double {
        player.duration > 0 ? player.duration : (currentTrack?.duration ?? 0)
    }

    var body: some View {
        LyricsSheet(
            controller: controller,
            track: lyricsTrack,
            cacheKey: cacheKey,
            artwork: artwork,
            isPlaying: player.isPlaying,
            position: player.position,
            duration: duration,
            playbackMode: model.playbackMode,
            volume: player.volume * 100,
            onPrevious: { model.playOffset(-1) },
            onNext: { model.playOffset(1) },
            onCycleMode: { model.cyclePlaybackMode() },
            onTogglePlayPause: { model.togglePlayPause() },
            onSeek: { model.player.seek(to: $0) },
            onVolumeChange: { model.player.setVolume($0 / 100) },
            onVolumeCommit: { model.player.setVolume($0 / 100) }
        )
        .task(id: currentTrack?.coverFileName) {
            if let track = currentTrack {
                artwork = await library.artwork(for: track) ?? DefaultArtwork.image
            } else {
                artwork = DefaultArtwork.image
            }
        }
    }
}
