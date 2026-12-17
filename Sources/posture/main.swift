import Foundation
import PostureKit

let usage = """
\(Format.bold("posture")) · slouch alerts from your AirPods

  posture                     watch your posture (calibrates on first run)
  posture calibrate           save your upright head position
  posture now                 one reading, exit 0 upright · 1 slouching
  posture stats [--days 7]    daily score, slouch time and nudges
  posture config              show or change settings
  posture doctor              check AirPods, permission and sensor
  posture bar                 open the menu bar app

options
  --threshold <deg>         tilt that counts as slouching (default 15)
  --grace <sec>             how long before a nudge (default 30)
  --repeat <sec>            how often a nudge repeats while slouching, 0 = once (default 90)
  --nudge-sound <name>      sound when you slouch (default Glass)
  --recover-sound <name>    sound when you sit back up (default Submarine)
                            one of: \(Sounds.system.joined(separator: ", ")) or none
  --quiet                   notifications without sound
  --json                    machine-readable output (JSONL for watch)
"""

struct Arguments {
    var command: String?
    var flags: Set<String> = []
    var values: [String: String] = [:]

    private static let valueOptions: Set<String> = ["threshold", "grace", "repeat", "days", "nudge-sound", "recover-sound"]

    init(_ raw: [String]) {
        var iterator = raw.makeIterator()
        while let arg = iterator.next() {
            if arg.hasPrefix("--") {
                let name = String(arg.dropFirst(2))
                guard Self.valueOptions.contains(name) else {
                    flags.insert(name)
                    continue
                }
                guard let value = iterator.next(), !value.hasPrefix("--") else { fail(MissingValue(option: name)) }
                values[name] = value
            } else if arg == "-h" {
                flags.insert("help")
            } else if command == nil {
                command = arg
            }
        }
    }

    func number(_ name: String) -> Double? {
        values[name].flatMap(Double.init)
    }

    func repeatEvery() -> Double? {
        guard let raw = values["repeat"] else { return nil }
        guard let seconds = Double(raw), RepeatInterval.valid(seconds) else {
            fail(InvalidRepeat(value: raw))
        }
        return seconds
    }

    func sound(_ name: String) -> String? {
        guard let raw = values[name] else { return nil }
        guard let sound = Sounds.match(raw) else { fail(UnknownSound(name: raw)) }
        return sound
    }
}

Responsibility.disclaimTerminal()

let args = Arguments(Array(CommandLine.arguments.dropFirst()))
let json = args.flags.contains("json")
let repeatEvery = args.repeatEvery()
let nudgeSound = args.sound("nudge-sound")
let recoverSound = args.sound("recover-sound")

MainActor.assumeIsolated {
    if args.flags.contains("help") || args.command == "help" {
        print(usage)
        exit(0)
    }

    switch args.command {
    case nil, "watch":
        let settings = Store.settings()
        let options = WatchOptions(
            threshold: args.number("threshold") ?? settings.threshold,
            grace: args.number("grace") ?? settings.grace,
            repeatEvery: repeatEvery ?? settings.repeatEvery,
            json: json,
            quiet: args.flags.contains("quiet"),
            nudgeSound: nudgeSound ?? settings.nudgeSound,
            recoverSound: recoverSound ?? settings.recoverSound
        )
        if let baseline = settings.baseline {
            Watch(baseline: baseline, options: options).start()
        } else {
            Calibrate.run { session in
                Watch(baseline: Store.settings().baseline!, options: options, session: session).start()
            }
        }
    case "calibrate":
        Calibrate.run()
    case "now":
        Commands.now(json: json)
    case "stats":
        Commands.stats(json: json, days: Int(args.number("days") ?? 7))
    case "bar":
        Commands.open()
    case "doctor":
        Doctor.run(json: json)
    case "config":
        Commands.config(threshold: args.number("threshold"), grace: args.number("grace"), repeatEvery: repeatEvery, nudgeSound: nudgeSound, recoverSound: recoverSound, json: json)
    case let other?:
        FileHandle.standardError.write(Data("Unknown command \(other)\n\n\(usage)\n".utf8))
        exit(2)
    }
}

dispatchMain()
