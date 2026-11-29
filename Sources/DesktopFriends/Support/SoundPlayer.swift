import AVFAudio
import Foundation

/// Plays short sound files from `Resources/Sounds/`. A missing file is simply silent, so
/// pets work before their sounds are added. No sound in quiet mode or when muted.
@MainActor
final class SoundPlayer {
    /// 0...1.
    var volume: Float = 0.6
    var muted = false
    /// Set by the watcher during meetings (Zoom, Teams, FaceTime, Google Meet).
    var quiet = false

    private let folder: URL?
    private var cache: [String: Data] = [:]
    private var playing: [AVAudioPlayer] = []

    init(resources: URL?) {
        folder = resources?.appending(path: "Sounds")
    }

    /// Plays `Resources/Sounds/<file>`. Returns true if a sound started.
    @discardableResult
    func play(_ file: String?) -> Bool {
        guard let file, !muted, !quiet, volume > 0, let folder else { return false }
        playing.removeAll { !$0.isPlaying }
        if cache[file] == nil {
            cache[file] = try? Data(contentsOf: folder.appending(path: file))
        }
        guard let data = cache[file], let player = try? AVAudioPlayer(data: data) else { return false }
        player.volume = volume
        guard player.play() else { return false }
        playing.append(player)
        return true
    }
}
