import Foundation

public enum RepeatInterval {
    public static let once = 0.0
    public static let range: ClosedRange<Double> = 15...3600
    public static let standard = 90.0

    /// Zero means once per slouch. Anything else has to clear the minimum, so a
    /// saved `1` can't repeat a nudge on every sensor sample.
    public static func valid(_ seconds: Double) -> Bool {
        seconds.isFinite && (seconds == once || range.contains(seconds))
    }

    public static func normalize(_ seconds: Double) -> Double {
        valid(seconds) ? seconds : standard
    }
}

public struct Settings: Codable, Sendable {
    public var baseline: Tilt?
    public var threshold = 15.0
    public var grace = 30.0
    public var repeatEvery = RepeatInterval.standard
    public var sound = true
    public var showAngle = false
    public var nudgeSound = Sounds.nudge
    public var recoverSound = Sounds.recover
    public var axes: Axes?
    public var mobility: Mobility?

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        baseline = try c.decodeIfPresent(Tilt.self, forKey: .baseline)
        threshold = try c.decodeIfPresent(Double.self, forKey: .threshold) ?? threshold
        grace = try c.decodeIfPresent(Double.self, forKey: .grace) ?? grace
        repeatEvery = try c.decodeIfPresent(Double.self, forKey: .repeatEvery).map(RepeatInterval.normalize) ?? repeatEvery
        sound = try c.decodeIfPresent(Bool.self, forKey: .sound) ?? sound
        showAngle = try c.decodeIfPresent(Bool.self, forKey: .showAngle) ?? showAngle
        nudgeSound = try c.decodeIfPresent(String.self, forKey: .nudgeSound).map { Sounds.canonical($0, fallback: Sounds.nudge) } ?? nudgeSound
        recoverSound = try c.decodeIfPresent(String.self, forKey: .recoverSound).map { Sounds.canonical($0, fallback: Sounds.recover) } ?? recoverSound
        axes = try c.decodeIfPresent(Axes.self, forKey: .axes)
        mobility = try c.decodeIfPresent(Mobility.self, forKey: .mobility)
    }
}

public enum Sounds {
    public static let system = ["Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero", "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"]
    public static let off = "none"
    public static let nudge = "Glass"
    public static let recover = "Submarine"

    public static func match(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.caseInsensitiveCompare(off) == .orderedSame { return off }
        return system.first { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    /// Settings written by the first cut of sound selection stored `""` for
    /// muted, so an empty name has to stay muted instead of falling back to
    /// the default sound. Anything else unrecognised gets the default.
    public static func canonical(_ name: String, fallback: String) -> String {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return off }
        return match(name) ?? fallback
    }

    public static func playing(_ name: String) -> String? {
        guard let name = match(name), name != off else { return nil }
        return name
    }
}

public struct Slot: Codable, Sendable {
    public var watched = 0.0
    public var slouched = 0.0

    public var upright: Double { watched > 0 ? 1 - slouched / watched : 1 }
}

public struct Day: Codable, Sendable {
    public var watched = 0.0
    public var slouched = 0.0
    public var alerts = 0
    public var bestStreak = 0.0
    public var hours: [String: Slot] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        watched = try c.decodeIfPresent(Double.self, forKey: .watched) ?? 0
        slouched = try c.decodeIfPresent(Double.self, forKey: .slouched) ?? 0
        alerts = try c.decodeIfPresent(Int.self, forKey: .alerts) ?? 0
        bestStreak = try c.decodeIfPresent(Double.self, forKey: .bestStreak) ?? 0
        hours = try c.decodeIfPresent([String: Slot].self, forKey: .hours) ?? [:]
    }

    public var score: Int {
        watched > 0 ? Int(((1 - slouched / watched) * 100).rounded()) : 100
    }

    public var hourly: [(hour: Int, slot: Slot)] {
        hours.compactMap { key, slot in Int(key).map { ($0, slot) } }.sorted { $0.hour < $1.hour }
    }

    mutating func add(_ seconds: Double, slouching: Bool, at date: Date) {
        let hour = String(Calendar.current.component(.hour, from: date))
        watched += seconds
        hours[hour, default: Slot()].watched += seconds
        if slouching {
            slouched += seconds
            hours[hour, default: Slot()].slouched += seconds
        }
    }
}

public enum Store {
    public static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/posture", isDirectory: true)

    private static let settingsURL = directory.appendingPathComponent("settings.json")
    private static let historyURL = directory.appendingPathComponent("history.json")

    public static func settings() -> Settings {
        read(settingsURL) ?? Settings()
    }

    public static func save(_ settings: Settings) {
        var settings = settings
        settings.repeatEvery = RepeatInterval.normalize(settings.repeatEvery)
        settings.nudgeSound = Sounds.canonical(settings.nudgeSound, fallback: Sounds.nudge)
        settings.recoverSound = Sounds.canonical(settings.recoverSound, fallback: Sounds.recover)
        write(settings, to: settingsURL)
    }

    public static func history() -> [String: Day] {
        read(historyURL) ?? [:]
    }

    public static func record(_ day: Day, on key: String) {
        var all = history()
        all[key] = day
        write(all, to: historyURL)
    }

    public static func dayKey(_ date: Date = .now) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }

    public static func recentKeys(_ count: Int, until date: Date = .now) -> [String] {
        (0..<count).reversed().compactMap { offset in
            Calendar.current.date(byAdding: .day, value: -offset, to: date).map { dayKey($0) }
        }
    }

    private static func read<T: Decodable>(_ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static func write<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
