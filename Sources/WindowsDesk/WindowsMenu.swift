// The notification area's menu (XP-208) is DSApp's `AppMenuModel`; this is starting with the session, as Windows keeps it.
import DSApp
import DSConfig
import PlatformWindows

extension LoginParts {
    package static let thisComputer: LoginParts = {
        let item = WindowsLoginItem()
        // The packaged program only: a build in a build folder is not what should start with the session.
        return LoginParts(state: { WindowsProgram.version == nil ? .unavailable : item.state }, unavailable: { nil },
                          set: { on in
                              // Off in Windows' own list is not a failure: the entry is there, and that list opens.
                              (item.set(on) == .off) == on ? L10n.t("app.appMenu.login.refused.error") : nil
                          }, settings: { WindowsLoginItem.openSettings() }, byInstaller: .here(()))
    }()
}
