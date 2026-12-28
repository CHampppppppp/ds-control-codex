import AHAPConversion
import DSBase
import Foundation

/// CFG-CORE: files a configuration may refer to — recorded voice, voice-coil waveforms, images. They live in `assets/`
/// next to the configuration file and are named by a relative path (`"assets/voice/water.m4a"`), so a configuration and
/// its `assets/` folder can be handed on together.
///
/// The path is checked before anything is read: it must start with `assets/`; no absolute path, `~`, empty segment,
/// `.`, `..`, backslash or control character; no segment may be a symbolic link (checked one by one, the link itself, with `Files.facts`); the
/// last is a regular file owned by this user. Then the kind's limits: voice ≤ 8 MB and ≤ 20 s, a waveform ≤ 3 s, an
/// image ≤ 256 KB.
///
/// A domain's parser calls `Configuration.asset(value, path, kind)` for a value that names a file; a missing or
/// oversize asset rejects the whole configuration, like any other wrong value.
package struct Assets {
    package enum Kind: String {
        case voice, coil, image
        package var extensions: Set<String> {
            switch self {
            case .voice: ["wav", "m4a", "mp3", "aiff"]
            case .coil: ["wav", "ahap"]   // CFG-HAPTIC: an AHAP file is rendered to the coils' waveform
            case .image: ["png", "svg"]
            }
        }
    }
    /// CFG-REMIND (maintainer 2026-11-24: 「确保最后可以生效的语音在 20 秒以内」): a voice that can be bound is at most
    /// 20 s; 8 MB holds 20 s of 48 kHz stereo 32-bit wav (Workshop writes 48 kHz mono 16-bit, 1.92 MB).
    package static let voiceBytes = 8_000_000, voiceSeconds = 20.0
    /// CFG-REMIND: what Workshop accepts to edit (import or recording); it saves only once cut to `voiceSeconds`.
    package static let rawBytes = 100_000_000, rawSeconds = 300.0
    package static let coilSeconds = 3.0
    /// CFG-HAPTIC (maintainer 2026-11-24): an AHAP file is text; 256 KB is far more than a 3-second pattern needs.
    package static let ahapBytes = 256 * 1024
    package static let imageBytes = 256 * 1024
    package static let rate = 48_000.0

    package enum Failure: Error, Equatable, CustomStringConvertible {
        case path(String), missing, notFile, link, owner, kind, tooLarge, tooLong, unreadable
        package var description: String {
            switch self {
            case .path(let why): L10n.t("app.assets.path.error", ["why": why])
            case .missing: L10n.t("app.assets.missing.error")
            case .notFile: L10n.t("app.assets.notFile.error")
            case .link: L10n.t("app.assets.link.error")
            case .owner: L10n.t("app.assets.owner.error")
            case .kind: L10n.t("app.assets.kind.error")
            case .tooLarge: L10n.t("app.assets.tooLarge.error")
            case .tooLong: L10n.t("app.assets.tooLong.error")
            case .unreadable: L10n.t("app.assets.unreadable.error")
            }
        }
    }

    /// The folder `assets/` is in: the configuration file's folder.
    package var root: URL
    /// Set by main to the configuration file's folder; tests make their own.
    package static var shared = Assets(root: URL(fileURLWithPath: AppFolders.configuration()))

    /// The checked file for a relative path, or why not.
    package func file(_ path: String, _ kind: Kind) throws -> URL {
        try Self.checkText(path)
        let segments = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard let ext = segments.last?.split(separator: ".").last.map({ $0.lowercased() }), segments.last!.contains("."),
              kind.extensions.contains(ext) else { throw Failure.kind }
        var url = root
        for (index, segment) in segments.enumerated() {
            url.appendPathComponent(segment)
            // XP-103: DSBase's look at the name itself (lstat on macOS; on Windows the reparse point is not followed).
            guard let facts = (try? Files.facts(url.path)) ?? nil else { throw Failure.missing }
            if facts.kind == .link { throw Failure.link }
            if index == segments.count - 1 {
                guard facts.kind == .file else { throw Failure.notFile }
                guard facts.ownedByThisUser else { throw Failure.owner }
            } else if facts.kind != .folder { throw Failure.notFile }
        }
        return url
    }
    package static func checkText(_ path: String) throws {
        guard path.hasPrefix("assets/") else { throw Failure.path(L10n.t("app.assets.path.prefix.error")) }
        guard !path.contains("\\"), !path.contains("~") else { throw Failure.path(L10n.t("app.assets.path.characters.error")) }
        guard !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) else { throw Failure.path(L10n.t("app.assets.path.control.error")) }
        for segment in path.split(separator: "/", omittingEmptySubsequences: false) where segment.isEmpty || segment == "." || segment == ".." {
            throw Failure.path(L10n.t("app.assets.path.segments.error"))
        }
    }
    private func data(_ url: URL, max: Int) throws -> Data {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max
        guard size <= max else { throw Failure.tooLarge }
        guard let data = try? Data(contentsOf: url) else { throw Failure.unreadable }
        guard data.count <= max else { throw Failure.tooLarge }
        return data
    }

    /// Recorded voice as 48 kHz mono.
    package func voice(_ path: String) throws -> [Float] {
        let url = try file(path, .voice)
        _ = try data(url, max: Self.voiceBytes)
        guard let facts = AudioDecoding.decoder.facts(url) else { throw Failure.unreadable }
        guard Double(facts.frames) / facts.sampleRate <= Self.voiceSeconds else { throw Failure.tooLong }
        guard let samples = AudioDecoding.mono(url, rate: Self.rate) else { throw Failure.unreadable }
        return samples
    }
    /// A voice-coil waveform: 48 kHz stereo wav, or an AHAP file rendered to one; at most 3 s (left, right).
    package func coil(_ path: String) throws -> (L: [Float], R: [Float]) {
        let url = try file(path, .coil)
        if url.pathExtension.lowercased() == "ahap" {
            let bytes = try data(url, max: Self.ahapBytes)
            guard let sound = try? AHAPWaveform.render(bytes, options: WaveformOptions(sampleRate: Self.rate)) else { throw Failure.unreadable }
            guard Double(sound.L.count) / Self.rate <= Self.coilSeconds else { throw Failure.tooLong }
            return sound
        }
        // XP-103: through PAL's AudioDecode (AVFoundation on macOS, as before).
        guard let facts = AudioDecoding.decoder.facts(url) else { throw Failure.unreadable }
        guard facts.sampleRate == Self.rate, facts.channels == 2 else { throw Failure.kind }
        guard Double(facts.frames) / Self.rate <= Self.coilSeconds else { throw Failure.tooLong }
        guard let channels = AudioDecoding.decoder.channels(url), channels.count >= 2 else { throw Failure.unreadable }
        return (channels[0], channels[1])
    }
    /// An image as a data URL the page can show (its CSP allows `data:`).
    package func imageURL(_ path: String) throws -> String {
        let url = try file(path, .image)
        let bytes = try data(url, max: Self.imageBytes)
        if url.pathExtension.lowercased() == "png" {
            guard bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) else { throw Failure.kind }
            return "data:image/png;base64," + bytes.base64EncodedString()
        }
        guard let text = String(data: bytes, encoding: .utf8), Self.safeSVG(text) else { throw Failure.kind }
        return "data:image/svg+xml;base64," + bytes.base64EncodedString()
    }
    /// An SVG whose root is `<svg`, with no script and no `on…=` event attribute.
    package static func safeSVG(_ text: String) -> Bool {
        let lower = text.lowercased()
        var body = Substring(lower).drop { $0.isWhitespace }
        if body.hasPrefix("<?xml"), let end = body.range(of: "?>") { body = body[end.upperBound...].drop { $0.isWhitespace } }
        guard body.hasPrefix("<svg") else { return false }
        guard !lower.contains("<script"), !lower.contains("javascript:"), !lower.contains("<foreignobject") else { return false }
        return lower.range(of: #"[\s/]on[a-z]+\s*="#, options: .regularExpression) == nil
    }
    package init(root: URL) { self.root = root }
}

extension Configuration {
    /// For a domain's parser: the value names an asset of this kind that exists and is within its limits.
    package static func asset(_ value: JSON, _ path: String, _ kind: Assets.Kind, in assets: Assets = .shared) throws -> String {
        guard let name = value.text else { throw Invalid(path, L10n.t("app.assets.path.required.error")) }
        do {
            switch kind {
            case .voice: _ = try assets.voice(name)
            case .coil: _ = try assets.coil(name)
            case .image: _ = try assets.imageURL(name)
            }
        } catch let failure as Assets.Failure {
            throw Invalid(path, failure.description)
        }
        return name
    }
}
