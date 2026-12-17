import Foundation
import MediaPlayer

/// Claims the system “now playing” position and routes F7/F8/F9 (and the
/// Control Center buttons) into the same actions as the on-screen controls.
enum MediaKeys {
    /// `addTarget(handler:)` adds up: registering twice would make one key
    /// press fire twice, so register only once per process.
    private static var installed = false

    static func install(
        onPrevious: @escaping () -> Void,
        onNext: @escaping () -> Void,
        onTogglePlayPause: @escaping () -> Void
    ) {
        guard !installed else { return }
        installed = true

        let center = MPRemoteCommandCenter.shared()

        func onMain(_ name: String, _ action: @escaping () -> Void) -> (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
            { _ in
                DispatchQueue.main.async {
                    // Logged so a press that never leads anywhere can be told
                    // apart: with this line the key did reach Voanisa; without
                    // it the key was routed somewhere else.
                    Diagnostics.log("媒体键：\(name)")
                    action()
                }
                return .success
            }
        }

        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget(handler: onMain("上一首", onPrevious))

        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget(handler: onMain("下一首", onNext))

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget(handler: onMain("播放/暂停", onTogglePlayPause))

        center.playCommand.isEnabled = true
        center.playCommand.addTarget(handler: onMain("播放", onTogglePlayPause))

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget(handler: onMain("暂停", onTogglePlayPause))

        MPNowPlayingInfoCenter.default().playbackState = .paused
        Diagnostics.log("媒体键已注册")
    }

    /// Takes the “now playing” position back from another app (usually Apple
    /// Music).
    ///
    /// mediaremoted routes the media keys to the app that most recently changed
    /// its playback state to playing. Apple Music does that on every track
    /// change (stopped → playing), so it can sit in front of Voanisa and the
    /// keys stop reaching here. Writing `playbackState` as paused → playing
    /// back-to-back is a real state change — writing `.playing` again while
    /// already playing is a no-op — and mediaremoted hands the position back.
    static func reclaimNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        center.playbackState = .paused
        center.playbackState = .playing
        Diagnostics.log("重新认领「正在播放」位置")
    }
}
