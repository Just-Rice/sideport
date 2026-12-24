import SwiftUI
import XCTest
@testable import Sideport

/// Draws every screen with made-up apps. Catches crashes, and with SIDEPORT_SHOTS set, saves what they look like.
@MainActor
final class ScreenTests: XCTestCase {
    private func day(_ n: Double) -> Date { Calendar.current.startOfDay(for: Date()).addingTimeInterval((n + 0.55) * 86_400) }

    private var store: Store {
        let s = sampleStore([sample("UTM", ends: day(1)), sample("Kodi", ends: day(4)), sample("Delta", ends: day(6)),
                             sample("iSH", ends: nil, onPhone: false), sample("Provenance", ends: nil, onPhone: false)])
        s.appIdQuota = AppIdQuota(available: 8, max: 10, nextFree: day(3))
        return s
    }

    private let info = IPAInfo(["path": ipa, "name": "Provenance", "bundle_id": "test.Provenance", "version": "3.0", "build": "12",
                                "min_os": "15.0", "size": 48_000_000, "extensions": ["Widget"], "has_watch": false])

    private func draw<V: View>(_ name: String, _ view: V, _ size: CGSize, dark: Bool = false) throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view)
        window.contentView = host
        window.setContentSize(size)
        window.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        window.close()
        guard let folder = ProcessInfo.processInfo.environment["SIDEPORT_SHOTS"] else { return }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
    }

    private let window = CGSize(width: 1120, height: 800)

    func testWeek() throws {
        try draw("week", RootView().environmentObject(store), window)
        try draw("week-dark", RootView().environmentObject(store), window, dark: true)
        try draw("week-small", RootView().environmentObject(store), CGSize(width: 860, height: 600))
    }

    func testWeekWhileRefreshing() throws {
        let s = store
        s.jobs = [Job(id: "1", appId: s.library[0].id, title: "UTM", stage: "Sending to the device", percent: 60),
                  Job(id: "2", appId: s.library[1].id, title: "Kodi", stage: Job.waiting)]
        s.run = Run(total: 2)
        try draw("week-refreshing", RootView().environmentObject(s), window)
    }

    func testWeekAllSet() throws {
        let s = store
        s.library[0].expires = day(6.2)
        s.library[1].expires = day(6.3)
        s.showToast("Removed Folium.", undo: {})
        try draw("week-done", RootView().environmentObject(s), window)
    }

    func testWeekWithTrouble() throws {
        let s = store
        s.library[0].expires = day(-1.5)
        s.library[1] = fail(s.library[1], "socket closed", phoneGone: true)
        s.library[3].installAfter = day(3)
        s.devices = []
        try draw("week-trouble", RootView().environmentObject(s), window)
    }

    func testTakingOff() throws {
        let s = store
        s.leaving = [Leaving(name: "UTM", udid: "phone", bundleId: "test.UTM.TEAM")]
        try draw("countdown", RootView().environmentObject(s), window)
    }

    func testEmptyWeek() throws {
        try draw("empty", RootView().environmentObject(sampleStore([])), window)
    }

    func testSignedOut() throws {
        let s = sampleStore([])
        s.accounts = []
        try draw("signed-out", RootView().environmentObject(s), window)
    }

    func testMenuBar() throws {
        try draw("menubar", MenuBarPanel().environmentObject(store), CGSize(width: 340, height: 270))
        try draw("menubar-dark", MenuBarPanel().environmentObject(store), CGSize(width: 340, height: 270), dark: true)
    }

    func testInstall() throws {
        let s = store, size = CGSize(width: 720, height: 700)
        let draft = Store.Draft(app: s.library[4], info: info, isNew: true)
        try draw("install", InstallSheet(draft: draft).environmentObject(s), size)
        for step in InstallSheet.Step.allCases {
            try draw("install-\(step)", InstallSheet(draft: draft, step: step).environmentObject(s), size)
        }
        s.appIdQuota = AppIdQuota(available: 0, max: 10, nextFree: day(3))
        s.deviceApps["phone"] = []
        try draw("install-no-app-ids", InstallSheet(draft: draft).environmentObject(s), size)
        try draw("install-change", InstallSheet(draft: Store.Draft(app: s.library[0], info: info, isNew: false)).environmentObject(s), size)
    }

    func testTrouble() throws {
        let s = store
        s.library[1] = fail(s.library[1], "socket closed", phoneGone: true)
        s.library[0].expires = day(7)
        let item = Store.TroubleCase(appId: s.library[1].id, done: [s.library[0].id])
        let size = CGSize(width: 680, height: 600)
        try draw("trouble", TroubleView(item: item, signIn: {}).environmentObject(s), size)
        s.library[1].clearTrouble()
        s.library[1].expires = day(7)
        try draw("trouble-over", TroubleView(item: item, signIn: {}).environmentObject(s), size)
    }

    func testOtherPages() throws {
        let s = store
        s.activity = [ActivityEntry(title: "Installed UTM", detail: "4.5 on iPhone in 41s", ok: true),
                      ActivityEntry(title: "Kodi didn't make it over", detail: "socket closed", ok: false)]
        try draw("phones", RootView(page: .phones).environmentObject(s), window)
        try draw("account", RootView(page: .account).environmentObject(s), window)
        try draw("history", RootView(page: .history).environmentObject(s), window)
        try draw("login", LoginSheet().environmentObject(s), CGSize(width: 480, height: 340))
        try draw("settings", SettingsView().environmentObject(s), CGSize(width: 560, height: 500))
    }
}
