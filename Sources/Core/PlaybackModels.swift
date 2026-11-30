import Foundation

/// What Kaset's `get player info` returns (only the fields MicPause needs).
struct PlayerInfo: Decodable, Equatable {
    struct Track: Decodable, Equatable {
        let videoId: String?
        let name: String?
        let artist: String?
    }

    let isPlaying: Bool
    let isPaused: Bool
    let currentTrack: Track?
}

/// Why a Kaset command did not work. Drives the discreet status messages.
enum PlaybackIssue: Equatable {
    case permissionDenied   // Apple Events permission refused (-1743)
    case commandFailed      // Kaset errored, timed out or gave no answer
    case unreadableState    // Kaset answered, but not with JSON we understand
}

/// Proof that MicPause (and nobody else) paused the music.
/// Resume is only allowed for the same process, still paused, on the same track.
struct PauseOwnership: Equatable {
    let pid: pid_t
    let trackID: String

    func allowsResume(currentPID: pid_t?, info: PlayerInfo) -> Bool {
        currentPID == pid && info.isPaused && info.currentTrack?.videoId == trackID
    }
}
