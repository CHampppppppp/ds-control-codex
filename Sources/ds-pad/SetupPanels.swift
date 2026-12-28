import AppKit
import UniformTypeIdentifiers

/// CFG-SETUP on this Mac: the save and open panels of `PageBridge+Setup.swift`.
extension PageBridge.SetupPanels {
    static let thisMac = PageBridge.SetupPanels(save: { name, zip in
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name + (zip ? ".dscsetup.zip" : ".dscsetup")
        if zip { panel.allowedContentTypes = [.zip] }
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }, open: {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.zip, .folder]
        panel.prompt = L10n.t("app.bridge.setup.inspect.action")
        return panel.runModal() == .OK ? panel.url : nil
    })
}
