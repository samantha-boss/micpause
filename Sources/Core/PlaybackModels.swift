import Foundation

/// The music players MicPause can control. Each is driven by its own AppleScript commands.
enum PlayerID: String, CaseIterable, Hashable {
    case kaset, spotify, music

    var displayName: String {
        switch self {
        case .kaset: return "Kaset"
        case .spotify: return "Spotify"
        case .music: return "Music"
        }
    }
}

/// A player's state, normalised across Kaset, Spotify and Music.
struct PlayerInfo: Decodable, Equatable {
    struct Track: Decodable, Equatable {
        /// Kaset: videoId. Spotify: track URI. Music: persistent ID (or name as a fallback).
        let id: String?
        let name: String?
        let artist: String?

        enum CodingKeys: String, CodingKey {
            case id = "videoId"
            case name, artist
        }
    }

    let isPlaying: Bool
    let isPaused: Bool
    let currentTrack: Track?
}

/// Turns each player's raw AppleScript reply into a `PlayerInfo`.
enum PlayerReply {
    static func parse(_ reply: String, for player: PlayerID) -> PlayerInfo? {
        switch player {
        case .kaset:
            return try? JSONDecoder().decode(PlayerInfo.self, from: Data(reply.utf8))
        case .spotify, .music:
            // "state" or "state\nid\nname\nartist" (Spotify and Music scripts, see PlayerController)
            let lines = reply.split(separator: "\n", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard let state = lines.first?.trimmingCharacters(in: .whitespaces) else { return nil }
            let playing = state == "playing"
            let paused = state == "paused"
            guard playing || paused || state == "stopped" || state == "fast forwarding" || state == "rewinding"
            else { return nil }
            func field(_ i: Int) -> String? {
                guard lines.indices.contains(i), !lines[i].isEmpty else { return nil }
                return lines[i]
            }
            let track = field(1).map { PlayerInfo.Track(id: $0, name: field(2), artist: field(3)) }
            return PlayerInfo(isPlaying: playing, isPaused: paused, currentTrack: track)
        }
    }
}

/// Why a player command did not work. Drives the discreet status messages.
enum PlaybackIssue: Equatable {
    case permissionDenied   // Apple Events permission refused (-1743)
    case commandFailed      // the player errored, timed out or gave no answer
    case unreadableState    // the player answered, but not with something we understand
}

struct PlayerIssue: Equatable {
    let player: PlayerID
    let kind: PlaybackIssue
}

/// Proof that MicPause (and nobody else) paused the music.
/// Resume is only allowed for the same process, still paused, on the same track.
struct PauseOwnership: Equatable {
    let pid: pid_t
    let trackID: String

    func allowsResume(currentPID: pid_t?, info: PlayerInfo) -> Bool {
        currentPID == pid && info.isPaused && info.currentTrack?.id == trackID
    }
}
