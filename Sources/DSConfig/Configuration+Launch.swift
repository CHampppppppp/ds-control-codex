import Foundation

/// CFG-CORE: the configuration in effect while the app runs, and this launch's command-line overrides.
///
/// The settings that used to be command-line flags only (`--no-haptics`, `--auto-send`, `--mic-gate` …) are now in
/// `config.json`. A flag still works, for this launch only: it is laid over the configuration every time it is
/// published (startup, page apply, file reload), never written to the file, and listed as a startup override on the page.
extension Configuration {
    /// The configuration in effect: Global as the store holds it, with this launch's overrides. Set by main at startup
    /// and on every publish; tests, which never set it, see the built-in one.
    package static var live: Configuration {
        get { liveValue }
        set { liveValue = newValue; liveObservers.forEach { $0(newValue) } }
    }
    private static var liveValue = Configuration.builtIn
    private static var liveObservers: [(Configuration) -> Void] = []
    /// Called with every new `live` value (for what must act on a change: the voice coils, the microphone lock, …).
    package static func observeLive(_ observer: @escaping (Configuration) -> Void) {
        liveObservers.append(observer)
        observer(live)
    }

    /// This process's arguments (the overrides are read from them on every publish). The App sets them once at start,
    /// before anything reads them, from arguments.txt: in this process, never by re-executing (MENUBAR-EXEC).
    package static var launchArguments = Array(CommandLine.arguments.dropFirst())
    /// A flag that overrides one setting for this launch.
    package struct LaunchFlag {
        package let flag: String
        package let path: String
        /// nil: a switch with no value; otherwise parses the flag's value (nil when it doesn't parse or is out of range).
        package let value: ((String) -> Any?)?
        package let fixed: Any?
        package let apply: (inout Configuration, Any) -> Void
    }
    private static func number(_ range: ClosedRange<Double>) -> (String) -> Any? {
        { Double($0).flatMap { $0.isFinite && range.contains($0) ? $0 : nil } }
    }
    private static func integer(_ range: ClosedRange<Int>) -> (String) -> Any? {
        { Int($0).flatMap { range.contains($0) ? $0 : nil } }
    }
    package static let launchFlags: [LaunchFlag] = [
        .init(flag: "--no-haptics", path: "haptics.enabled", value: nil, fixed: false) { $0.haptics.enabled = $1 as! Bool },
        .init(flag: "--rumble-strength", path: "haptics.rumbleStrength", value: integer(0...255), fixed: nil) { $0.haptics.rumbleStrength = $1 as! Int },
        .init(flag: "--no-light", path: "light.enabled", value: nil, fixed: false) { $0.light.enabled = $1 as! Bool },
        .init(flag: "--no-hid-light", path: "light.hid", value: nil, fixed: false) { $0.light.hid = $1 as! Bool },
        .init(flag: "--no-breathe", path: "light.breathe", value: nil, fixed: false) { $0.light.breathe = $1 as! Bool },
        .init(flag: "--no-reactive", path: "light.reactive", value: nil, fixed: false) { $0.light.reactive = $1 as! Bool },
        .init(flag: "--mic-gate", path: "light.meter.gateDB", value: number(0...40), fixed: nil) { $0.light.gateDB = $1 as! Double },
        .init(flag: "--mic-range", path: "light.meter.rangeDB", value: number(3...60), fixed: nil) { $0.light.rangeDB = $1 as! Double },
        .init(flag: "--mic-floor", path: "light.meter.floorDB", value: number(-100...0), fixed: nil) { $0.light.floorDB = $1 as? Double },
        .init(flag: "--mic-ceil", path: "light.meter.ceilDB", value: number(-100...0), fixed: nil) { $0.light.ceilDB = $1 as? Double },
        .init(flag: "--safe-threshold", path: "parameters.safeThreshold", value: number(0.7...0.98), fixed: nil) { $0.parameters.numbers["safeThreshold"] = $1 as? Double },
        .init(flag: "--safe-trigger", path: "triggerUses.safety-wall", value: { $0 == "damped" ? "damped-wall" : nil }, fixed: nil) { $0.triggerUses[use: "safety-wall"] = $1 as! String },
        .init(flag: "--auto-send", path: "dictation.autoSend", value: nil, fixed: true) { $0.dictation.autoSend = $1 as! Bool },
        .init(flag: "--send-delay-ms", path: "dictation.sendDelayMs", value: integer(0...5000), fixed: nil) { $0.dictation.sendDelayMs = $1 as! Int },
        .init(flag: "--haptic-delay-ms", path: "dictation.hapticDelayMs", value: integer(0...2000), fixed: nil) { $0.dictation.hapticDelayMs = $1 as! Int },
        .init(flag: "--no-desktop", path: "input.desktopAtLaunch", value: nil, fixed: false) { $0.input.desktopAtLaunch = $1 as! Bool },
    ]
    /// The overrides these arguments ask for, as path → value. A flag whose value doesn't parse is left out, so the
    /// setting stays as configured (as these flags always fell back to their default).
    package static func launchOverrides(_ arguments: [String]) -> [(LaunchFlag, Any)] {
        launchFlags.compactMap { flag in
            guard let index = arguments.firstIndex(of: flag.flag) else { return nil }
            if let parse = flag.value {
                guard index + 1 < arguments.count, let value = parse(arguments[index + 1]) else { return nil }
                return (flag, value)
            }
            return flag.fixed.map { (flag, $0) }
        }
    }
    /// This configuration with the launch's overrides laid over it. Never written back.
    package func applyingLaunch(_ arguments: [String]) -> Configuration {
        var result = self
        for (flag, value) in Self.launchOverrides(arguments) { flag.apply(&result, value) }
        if (try? Self.validate(result.parameters)) == nil { return self }
        if (try? result.light.check(at: "light")) == nil { result.light = light }
        return result
    }
}
