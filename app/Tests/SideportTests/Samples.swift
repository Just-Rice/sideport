import Foundation
@testable import Sideport

/// Tuesday 22 December 2026, 10 in the morning, in UTC.
let tuesday = parseDate("2026-12-22T10:00:00Z")!
let dates: Dates = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return Dates(now: tuesday, calendar: c)
}()

/// An IPA path that exists, since a missing one changes what Sideport says.
let ipa: String = {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("sideport-test.ipa")
    try? Data().write(to: url)
    return url.path
}()

func sample(_ name: String, ends: Date?, signed: Date? = nil, onPhone: Bool = true) -> LibraryApp {
    var app = LibraryApp(ipaPath: ipa, originalName: name, originalBundleId: "test.\(name)", version: "1.0")
    app.expires = ends
    if onPhone {
        app.installedBundleId = "test.\(name).TEAM"
        app.lastSigned = signed ?? ends?.addingTimeInterval(-7 * 86_400)
    }
    return app
}

func at(_ s: String) -> Date { parseDate("2026-12-\(s):00Z")! }

let samplePhone = DeviceInfo(["udid": "phone", "name": "iPhone", "model": "iPhone17,1", "ios": "26.1", "connection": "usb",
                              "wifi_enabled": true, "paired": true])

@MainActor
func sampleStore(_ apps: [LibraryApp]) -> Store {
    let store = Store(live: false)
    store.devices = [samplePhone]
    store.accounts = [AccountInfo(["email": "someone@example.com", "first_name": "Sam", "team": "TEAM", "selected": true])]
    store.accountsLoaded = true
    store.library = apps.map { app in
        var app = app
        if app.isInstalled { app.deviceUDID = "phone" }
        return app
    }
    store.deviceApps["phone"] = apps.filter(\.isInstalled).map {
        DeviceApp(["bundle_id": $0.installedBundleId!, "name": $0.displayName, "version": "1.0", "signer": "Apple Development"])
    }
    return store
}

func fail(_ app: LibraryApp, _ message: String, phoneGone: Bool = false) -> LibraryApp {
    var app = app
    app.lastError = message
    app.troubleKind = Trouble.Kind(message: message, phoneGone: phoneGone).rawValue
    app.lastFailed = Date()
    app.failures = 1
    return app
}
