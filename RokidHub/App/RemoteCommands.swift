import MediaPlayer

/// Sperrbildschirm, Kontrollzentrum und Kopfhörer-Tasten steuern den aktiven Modus.
@MainActor
enum RemoteCommands {
    static func setup() {
        let center = MPRemoteCommandCenter.shared()
        center.togglePlayPauseCommand.addTarget { _ in
            Hub.shared.handleToggle()
            return .success
        }
        center.playCommand.addTarget { _ in
            Hub.shared.handleToggle(forcePlay: true)
            return .success
        }
        center.pauseCommand.addTarget { _ in
            Hub.shared.handlePause()
            return .success
        }
        center.nextTrackCommand.addTarget { _ in
            Hub.shared.handleStep(1)
            return .success
        }
        center.previousTrackCommand.addTarget { _ in
            Hub.shared.handleStep(-1)
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Hub.shared.player.seek(to: event.positionTime)
            return .success
        }
    }

    /// Zeigt Titel und Position auf dem Sperrbildschirm.
    static func updateNowPlaying(title: String?, duration: Double, position: Double, playing: Bool) {
        guard let title else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "Rokid GlassCast",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
    }
}
