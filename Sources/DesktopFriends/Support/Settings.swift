import Foundation

/// User settings. Stored as JSON in the app's own Application Support folder (not in
/// UserDefaults), so the app reads and writes only its own folder.
struct AppSettings: Codable, Equatable, Sendable {
    enum Ground: String, Codable, Sendable {
        /// Dogs walk on top of the Dock (the bottom of the visible area).
        case dockTop
        /// Dogs walk along the bottom edge of the screen, in front of the Dock.
        case screenEdge
    }

    var ground: Ground = .dockTop
    var soundVolume: Float = 0.6
    var soundMuted = false
    /// Height in points of the area the dogs live in.
    var stripHeight: Double = 200
    /// 1 = normal size (230 screen points per meter). For screens without their own size.
    var dogSize: Double = 1
    /// Size per screen, by the screen's name (dogs look bigger on a small laptop screen).
    var screenSizes: [String: Double] = [:]
    /// Dogs walk to the next screen by themselves. Off: only you carry them.
    var walksBetweenScreens = true
    /// How lively the dogs are: active, or chill (less and slower walking, more resting).
    var dogsEnergy: Liveliness = .active
    /// Which pets to show (folder names under Resources/Pets).
    var pets: [String] = ["shiba", "golden", "corgi"]
    var watcher = WatcherConfig()
    var snooze = SnoozeState()

    static let sizeRange = 0.4...1.6

    /// The size dogs have on a screen, kept in a sensible range.
    func size(onScreen name: String) -> Double {
        min(max(screenSizes[name] ?? dogSize, Self.sizeRange.lowerBound), Self.sizeRange.upperBound)
    }

    init() {}

    init(from decoder: Decoder) throws {
        // Missing keys keep their defaults, so older files still load.
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ground = try c.decodeIfPresent(Ground.self, forKey: .ground) ?? .dockTop
        soundVolume = try c.decodeIfPresent(Float.self, forKey: .soundVolume) ?? 0.6
        soundMuted = try c.decodeIfPresent(Bool.self, forKey: .soundMuted) ?? false
        stripHeight = try c.decodeIfPresent(Double.self, forKey: .stripHeight) ?? 200
        dogSize = try c.decodeIfPresent(Double.self, forKey: .dogSize) ?? 1
        screenSizes = try c.decodeIfPresent([String: Double].self, forKey: .screenSizes) ?? [:]
        walksBetweenScreens = try c.decodeIfPresent(Bool.self, forKey: .walksBetweenScreens) ?? true
        dogsEnergy = (try? c.decodeIfPresent(Liveliness.self, forKey: .dogsEnergy)) ?? .active
        pets = try c.decodeIfPresent([String].self, forKey: .pets) ?? ["shiba", "golden", "corgi"]
        watcher = try c.decodeIfPresent(WatcherConfig.self, forKey: .watcher) ?? WatcherConfig()
        snooze = try c.decodeIfPresent(SnoozeState.self, forKey: .snooze) ?? SnoozeState()
    }
}

@MainActor
final class SettingsStore {
    private(set) var settings: AppSettings
    let fileURL: URL?

    /// Loads `~/Library/Application Support/DesktopFriends/settings.json`, or defaults.
    init(fileURL: URL? = SettingsStore.defaultURL()) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = saved
        } else {
            settings = AppSettings()
        }
    }

    func update(_ change: (inout AppSettings) -> Void) {
        var next = settings
        change(&next)
        guard next != settings else { return }
        settings = next
        save()
    }

    private func save() {
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(settings).write(to: fileURL, options: .atomic)
        } catch {
            debugLog("settings: could not save: \(error)")
        }
    }

    static func defaultURL() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "DesktopFriends/settings.json")
    }
}
