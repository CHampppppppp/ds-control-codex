import AppKit
import Foundation
import UniformTypeIdentifiers

/// CFG-WHEEL on this Mac: the picture panel, where an App is, and its icon. The rest is `PageBridge+Wheel.swift`.
extension WheelImages {
    /// Where an `open:` target's App is.
    static var application: (String) -> URL? = installed
    static func onThisMac(_ target: String) -> App? {
        application(target).map { url in
            App(name: Bundle(url: url)?.bundleIdentifier ?? url.deletingPathExtension().lastPathComponent) {
                pngIcon(NSWorkspace.shared.icon(forFile: url.path))
            }
        }
    }
    static func panel() -> URL? {
        let panel = NSOpenPanel(); panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .svg]; panel.prompt = L10n.t("app.bridge.wheel.chooseIcon.action")
        return panel.runModal() == .OK ? panel.url : nil
    }
    static func installed(_ target: String) -> URL? {
        if target.hasPrefix("/") || target.hasPrefix("~") {
            let url = URL(fileURLWithPath: (target as NSString).expandingTildeInPath)
            return url.pathExtension.lowercased() == "app" && FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        guard !target.contains(":"), !target.contains("/") else { return nil }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: target)
    }
    /// The icon drawn at 128 px (a droplet is at most about 60 px across on a Retina screen), well under the size limit.
    static func pngIcon(_ icon: NSImage, side: Int = 128) -> Data? {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        return bitmap.representation(using: .png, properties: [:])
    }
}
