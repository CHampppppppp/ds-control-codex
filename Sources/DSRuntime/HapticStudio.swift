// HapticStudio.swift — CFG-HAPTIC: what the 「音圈」 page asks of the App (design 2.5). The page holds the cue being
// edited (saved or not) as the configuration's JSON; the App reads it with the same strict parser, renders it, plays it
// on the controller, imports wav / AHAP into `assets/haptics/` and writes a rendered cue out as a wav.

import DSBase
import DSConfig
import Foundation
import VoiceCoil

package struct HapticStudioError: Error, CustomStringConvertible {
    package let description: String
    package init(_ description: String) { self.description = description }
}

package final class HapticStudio {
    /// The system's side the studio uses; tests give their own.
    package struct Port {
        /// A sound file as 48 kHz stereo, at most `Assets.coilSeconds` long.
        package var decode: (URL) throws -> (L: [Float], R: [Float])
        package var pick: () -> URL?
        package var saveTo: (String) -> URL?
        package var play: ([Float], [Float]) -> Bool
        package var stop: () -> Void
        package var forwarding: () -> Bool
        package init(decode: @escaping (URL) throws -> (L: [Float], R: [Float]), pick: @escaping () -> URL?, saveTo: @escaping (String) -> URL?,
                     play: @escaping ([Float], [Float]) -> Bool, stop: @escaping () -> Void, forwarding: @escaping () -> Bool) {
            self.decode = decode; self.pick = pick; self.saveTo = saveTo; self.play = play; self.stop = stop; self.forwarding = forwarding
        }
    }
    /// The app gives it its port; until then it has no files and plays nothing.
    package static let shared = HapticStudio(port: .init(decode: { _ in throw Assets.Failure.unreadable }, pick: { nil }, saveTo: { _ in nil },
                                                 play: { _, _ in false }, stop: {}, forwarding: { false }))
    package var port: Port
    package var haptics: () -> Configuration.Haptics = { Configuration.live.haptics }
    package var assets: () -> Assets = { Assets.shared }
    package var feel: () -> (feel: String, strength: Double) = { (VoiceCoilHaptics.shared.feel, VoiceCoilHaptics.shared.strength) }
    package init(port: Port) { self.port = port }

    // MARK: Reading the page's cue

    package static func json(_ value: Any) throws -> Configuration.JSON {
        guard JSONSerialization.isValidJSONObject([value]) else { throw HapticStudioError(L10n.t("app.hapticStudio.notJSON.error")) }
        let data = try JSONSerialization.data(withJSONObject: [value])
        var parser = try Configuration.Parser(data)
        guard case .array(let items) = try parser.parse(), let item = items.first else { throw HapticStudioError(L10n.t("app.hapticStudio.notJSON.error")) }
        return item
    }

    /// The configuration in effect with the page's unsaved materials, voicing and cues in place of its own (each only
    /// when sent), checked across fields like a saved one.
    package func block(materials: Any?, voicing: Any?, cues: Any?) throws -> Configuration.Haptics {
        var block = haptics()
        if let materials {
            guard let fields = try Self.json(materials).fields else { throw HapticStudioError(L10n.t("app.hapticStudio.materials.error")) }
            guard fields.count <= HapticLimits.maxMaterials else { throw HapticStudioError(L10n.t("app.hapticStudio.tooManyMaterials.error", ["max": HapticLimits.maxMaterials])) }
            block.materials = try fields.mapValues { try HapticCueParser.material($0, "materials") }
            for name in fields.keys { try HapticCueParser.name(name, "materials." + name) }
        }
        if let voicing {
            guard let fields = try Self.json(voicing).fields else { throw HapticStudioError(L10n.t("app.hapticStudio.voicing.error")) }
            for (key, value) in fields {
                switch key {
                case "lowHz": block.voicing.lowHz = try Configuration.number(value, "voicing.lowHz", HapticLimits.voicingHz)
                case "highHz": block.voicing.highHz = try Configuration.number(value, "voicing.highHz", HapticLimits.voicingHz)
                case "attackMS": block.voicing.attackMS = try Configuration.number(value, "voicing.attackMS", HapticLimits.attackMS)
                case "releaseMS": block.voicing.releaseMS = try Configuration.number(value, "voicing.releaseMS", HapticLimits.releaseMS)
                default: throw Configuration.Invalid("voicing." + key, L10n.t("app.hapticCueLibrary.unknownField.error"))
                }
            }
        }
        if let cues {
            guard let fields = try Self.json(cues).fields else { throw HapticStudioError(L10n.t("app.hapticStudio.cues.error")) }
            block.cues = try Dictionary(uniqueKeysWithValues: fields.map { name, value in
                try HapticCueParser.name(name, "cues." + name)
                return (name, try HapticCueParser.cue(value, "cues." + name))
            })
        }
        if block.materials[block.feel] == nil, HapticMaterial.builtIn[block.feel] == nil { block.feel = "rubber" }
        // Events may name cues the page is about to remove; only the cues and materials matter for rendering.
        block.events = [:]
        try block.check(at: "haptics")
        return block
    }

    /// A cue named in the block (built-in or the page's), or sent as a definition.
    package func render(name: String?, cue: Any?, block: Configuration.Haptics, gain: Double = 1, pan: Double = 0,
                feel override: String? = nil, strength fixed: Double? = nil) throws -> (L: [Float], R: [Float]) {
        let (feel, strength) = feel()
        let chosenFeel = override ?? feel
        let level = (fixed ?? strength) * gain
        if let cue {
            let definition = try HapticCueParser.cue(try Self.json(cue), "cue")
            var checked = block
            checked.cues["page-cue-preview"] = definition
            try checked.check(at: "haptics")
            return try HapticCueRenderer(materials: block.allMaterials, voicing: block.voicing, feel: chosenFeel, strength: level, pan: pan).render(definition)
        }
        guard let name else { throw HapticStudioError(L10n.t("app.hapticStudio.cueRequired.error")) }
        return try HapticCueRouting.render(cue: name, feel: chosenFeel, strength: level, pan: pan, haptics: block)
    }

    /// Peaks per 10 ms (480 samples), for the page's waveform.
    package static func peaks(_ samples: [Float]) -> [Double] {
        stride(from: 0, to: samples.count, by: 480).map { start in
            Double(samples[start..<min(samples.count, start + 480)].reduce(0) { max($0, abs($1)) })
        }
    }
    package static func summary(_ sound: (L: [Float], R: [Float])) -> [String: Any] {
        ["seconds": Double(sound.L.count) / defaultSampleRate, "left": peaks(sound.L), "right": peaks(sound.R)]
    }

    package func preview(_ sound: (L: [Float], R: [Float])) -> Bool {
        if port.forwarding() { return false }
        return port.play(sound.L, sound.R)
    }

    // MARK: Files

    /// Picks a wav or AHAP file, checks it and copies it into `assets/haptics/` (a wav is converted to 48 kHz stereo).
    package func importFile() throws -> (path: String, seconds: Double)? {
        guard let url = port.pick() else { return nil }
        let ext = url.pathExtension.lowercased()
        guard ext == "wav" || ext == "ahap" else { throw HapticStudioError(L10n.t("app.hapticStudio.importKind.error")) }
        let base = Self.fileName(url.deletingPathExtension().lastPathComponent)
        let data: Data
        if ext == "ahap" {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max
            guard size <= Assets.ahapBytes, let bytes = try? Data(contentsOf: url) else { throw Assets.Failure.tooLarge }
            data = bytes
        } else {
            let sound = try port.decode(url)
            guard Double(sound.L.count) / Assets.rate <= Assets.coilSeconds else { throw Assets.Failure.tooLong }
            data = Self.wav(sound)
        }
        let assets = assets()
        let folder = try Self.folder(assets.root)
        var name = base, index = 2
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(name).\(ext)").path) {
            name = "\(base)-\(index)"; index += 1
        }
        let path = "assets/haptics/\(name).\(ext)"
        let file = folder.appendingPathComponent("\(name).\(ext)")
        try data.write(to: file, options: .withoutOverwriting)
        do {
            let sound = try assets.coil(path)
            return (path, Double(sound.L.count) / Assets.rate)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    /// Writes the sound as a 48 kHz stereo wav where the save panel says; nil when cancelled.
    package func export(_ sound: (L: [Float], R: [Float]), name: String) throws -> String? {
        guard let url = port.saveTo(Self.fileName(name) + ".wav") else { return nil }
        try Self.wav(sound).write(to: url, options: .atomic)
        return url.path
    }

    /// `assets/haptics/`, made when missing; no link anywhere on the way.
    package static func folder(_ root: URL) throws -> URL {
        var cursor = root
        for part in ["assets", "haptics"] {
            cursor.appendPathComponent(part, isDirectory: true)
            var found = try Files.facts(cursor.path)
            if found == nil {
                try FileManager.default.createDirectory(at: cursor, withIntermediateDirectories: false)
                found = try Files.facts(cursor.path)
            }
            guard let found else { throw Assets.Failure.missing }
            guard found.kind == .folder, found.ownedByThisUser else { throw Assets.Failure.link }
        }
        return cursor
    }

    /// A file name the asset paths accept: letters, digits and `-`, at most 40.
    package static func fileName(_ text: String) -> String {
        let cleaned = text.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
        let name = String(cleaned).split(separator: "-").joined(separator: "-").prefix(40)
        return name.isEmpty ? "haptic" : Files.namesDevice(String(name)) ? "\(name)-haptic" : String(name)
    }

    /// 48 kHz stereo 16-bit PCM wav.
    package static func wav(_ sound: (L: [Float], R: [Float])) -> Data {
        let frames = min(sound.L.count, sound.R.count)
        var data = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + frames * 4))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(2); u32(48_000); u32(48_000 * 4); u16(4); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(UInt32(frames * 4))
        for i in 0..<frames {
            for x in [sound.L[i], sound.R[i]] {
                let v = x.isFinite ? max(-1, min(1, x)) : 0
                u16(UInt16(bitPattern: Int16((v * 32767).rounded())))
            }
        }
        return data
    }
}
