import AppKit
import Foundation
import ServiceManagement
import SQLite3
import UniformTypeIdentifiers
import UserNotifications

@MainActor
final class Store: ObservableObject {
    static let shared = Store()
    /// Sideloaded apps a free Apple ID can have on one phone at a time.
    nonisolated static let freeAppLimit = 3

    @Published var library: [LibraryApp] = []
    @Published var devices: [DeviceInfo] = []
    @Published var accounts: [AccountInfo] = []
    @Published var jobs: [Job] = []
    @Published var prompt: Prompt?
    /// The sign-in sheet is open; it shows two-factor prompts itself.
    @Published var signingIn = false
    @Published var activity: [ActivityEntry] = []
    @Published var engineLog: [String] = []
    @Published var engineReady = false
    @Published var engineError: String?
    @Published var toast: Toast?
    @Published var draft: Draft?
    @Published var deviceApps: [String: [DeviceApp]] = [:]
    @Published var appIdQuota: AppIdQuota?
    @Published var accountsLoaded = false

    /// What's being worked through now, or nil when idle.
    @Published var run: Run?
    /// Names left over from a run the person stopped, until something else happens.
    @Published var stopped: [String] = []
    /// Apps counting down to being deleted from the phone. Nothing has happened to them yet.
    @Published var leaving: [Leaving] = []
    /// The app whose failure the window is explaining.
    @Published var trouble: TroubleCase?

    struct Toast: Equatable {
        var id = UUID()
        var text: String
        var undo: (() -> Void)?
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }

    struct TroubleCase: Identifiable, Equatable {
        var id: UUID { appId }
        var appId: UUID
        /// Apps from the same run that did finish.
        var done: [UUID] = []
        /// The app that came off to make room, if that had already happened.
        var swappedOut: String?
    }

    @Published var selectedDeviceUDID: String? {
        didSet { UserDefaults.standard.set(selectedDeviceUDID, forKey: "device") }
    }
    @Published var autoRefresh: Bool = UserDefaults.standard.object(forKey: "autoRefresh") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoRefresh, forKey: "autoRefresh") }
    }
    @Published var refreshWhenDaysLeft: Double = UserDefaults.standard.object(forKey: "refreshDays") as? Double ?? 2 {
        didSet { UserDefaults.standard.set(refreshWhenDaysLeft, forKey: "refreshDays") }
    }
    /// The library folder: every IPA in it shows up as an app, like a games folder in an emulator.
    @Published var watchFolder: String = UserDefaults.standard.string(forKey: "watchFolder") ?? (NSHomeDirectory() + "/IPAs") {
        didSet {
            UserDefaults.standard.set(watchFolder, forKey: "watchFolder")
            Task { await syncFolder() }
        }
    }
    /// IPAs removed from the library, so the folder sync doesn't bring them back.
    private var hiddenIPAs: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "hiddenIPAs") ?? []) {
        didSet { UserDefaults.standard.set(Array(hiddenIPAs), forKey: "hiddenIPAs") }
    }
    @Published var openAtLogin: Bool = SMAppService.mainApp.status == .enabled {
        didSet {
            guard openAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do {
                if openAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                showToast("Couldn't change Open at Login: \(error.localizedDescription)")
            }
        }
    }
    @Published var notify: Bool = UserDefaults.standard.object(forKey: "notify") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(notify, forKey: "notify")
            if notify { askToNotify() }
        }
    }
    @Published var certificateMode: String = UserDefaults.standard.string(forKey: "certificateMode") ?? "auto" {
        didSet { UserDefaults.standard.set(certificateMode, forKey: "certificateMode") }
    }

    /// The install sheet's working copy: a new IPA, or an existing app being edited.
    struct Draft: Identifiable {
        var id = UUID()
        var app: LibraryApp
        var info: IPAInfo
        var isNew: Bool
        var exportOnly = false
    }

    let engine = Engine()
    private var timers: [Timer] = []
    private var jobQueue: [() async -> Void] = []
    private var running = false
    /// Swaps that have been agreed to but not done yet: app in the library to the bundle ID coming off the phone.
    var swaps: [UUID: (bundleId: String, name: String)] = [:]
    private var swappedOut: [UUID: String] = [:]
    /// False for a Store that only holds sample data: no engine, timers, notifications or saving.
    private let live: Bool

    static var dataDir: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Sideport")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// `live: false` makes an empty Store for tests and previews.
    init(live: Bool = true) {
        self.live = live
        guard live else { return }
        selectedDeviceUDID = UserDefaults.standard.string(forKey: "device")
        loadLibrary()
        loadActivity()
        engine.onEvent = { e in Task { @MainActor in Store.shared.handle(event: e) } }
        engine.onLog = { line in Task { @MainActor in Store.shared.appendLog(line) } }
        do {
            try engine.start()
        } catch {
            engineError = "Couldn't start the engine: \(error.localizedDescription)"
        }
        Task {
            await reloadAccounts()
            await reloadQuota()
            await reloadDevices()
            // `open Sideport.app --args -importSideloadly YES` runs the import at launch (used for testing).
            if UserDefaults.standard.bool(forKey: "importSideloadly"), library.isEmpty { await importSideloadly() }
            await syncFolder()
        }
        timers.append(Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            Task { @MainActor in await Store.shared.syncFolder() }
        })
        timers.append(Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            Task { @MainActor in await Store.shared.reloadDevices() }
        })
        // Every 15 minutes: refresh what's due on a connected device, warn about what's about to expire.
        timers.append(Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { _ in
            Task { @MainActor in Store.shared.backgroundCheck() }
        })
        if notify { askToNotify() }
    }

    private func askToNotify() {
        guard live else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    // MARK: - Persistence

    private var libraryURL: URL { Store.dataDir.appendingPathComponent("library.json") }
    private var activityURL: URL { Store.dataDir.appendingPathComponent("activity.json") }

    private func loadLibrary() {
        guard let data = try? Data(contentsOf: libraryURL) else { return }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        library = (try? d.decode([LibraryApp].self, from: data)) ?? []
    }

    func saveLibrary() {
        guard live else { return }
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? e.encode(library).write(to: libraryURL, options: .atomic)
    }

    private func loadActivity() {
        guard let data = try? Data(contentsOf: activityURL) else { return }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        activity = (try? d.decode([ActivityEntry].self, from: data)) ?? []
    }

    private func log(_ title: String, _ detail: String, ok: Bool) {
        activity.insert(ActivityEntry(title: title, detail: detail, ok: ok), at: 0)
        if activity.count > 300 { activity.removeLast(activity.count - 300) }
        guard live else { return }
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        try? e.encode(activity).write(to: activityURL, options: .atomic)
    }

    private func appendLog(_ line: String) {
        engineLog.append(line)
        if engineLog.count > 2000 { engineLog.removeFirst(engineLog.count - 2000) }
    }

    /// A passing message. With `undo` it stays as long as the countdown for taking an app off the phone.
    func showToast(_ text: String, undo: (() -> Void)? = nil) {
        let t = Toast(text: text, undo: undo)
        toast = t
        Task {
            try? await Task.sleep(nanoseconds: UInt64((undo == nil ? 4 : Leaving.seconds) * 1_000_000_000))
            if toast == t { toast = nil }
        }
    }

    // MARK: - Engine events

    private func handle(event e: [String: Any]) {
        switch e["event"] as? String {
        case "ready":
            engineReady = true
        case "progress":
            guard let job = e["job"] as? String, let i = jobs.firstIndex(where: { $0.id == job }) else { return }
            jobs[i].stage = e["stage"] as? String ?? jobs[i].stage
            jobs[i].percent = (e["percent"] as? NSNumber)?.doubleValue ?? jobs[i].percent
        case "replaced":
            // A swap got as far as taking the old app off, whatever happens to the new one.
            guard let bundleId = e["bundle_id"] as? String, let udid = e["udid"] as? String else { return }
            if let job = e["job"] as? String, let appId = jobs.first(where: { $0.id == job })?.appId {
                swappedOut[appId] = swaps[appId]?.name
                swaps[appId] = nil
            }
            markOffPhone(bundleId: bundleId, udid: udid)
        case "prompt":
            let phones = (e["phones"] as? [[String: Any]] ?? []).map { p in
                (id: (p["id"] as? NSNumber)?.intValue ?? 0, label: "Phone ending in \(p["last_two"] as? String ?? "??")")
            }
            prompt = Prompt(id: e["prompt"] as? String ?? "", kind: e["kind"] as? String ?? "",
                            method: e["method"] as? String ?? "device", phones: phones,
                            message: e["message"] as? String ?? "")
            NSApp.activate(ignoringOtherApps: true)
        default:
            break
        }
    }

    func answerPrompt(_ fields: [String: Any]) {
        guard let p = prompt else { return }
        engine.answer(p.id, fields)
        prompt = nil
    }

    // MARK: - Devices and accounts

    var selectedDevice: DeviceInfo? {
        devices.first { $0.udid == selectedDeviceUDID } ?? devices.first
    }

    func reloadDevices() async {
        guard let list = try? await engine.call("devices") as? [[String: Any]] else { return }
        let new = list.map(DeviceInfo.init)
        if new != devices {
            let appeared = new.filter { d in !devices.contains { $0.udid == d.udid } }
            devices = new
            if selectedDeviceUDID == nil || !new.contains(where: { $0.udid == selectedDeviceUDID }) {
                if let first = new.first { selectedDeviceUDID = first.udid }
            }
            if !appeared.isEmpty { backgroundCheck() }
        }
    }

    func loadDeviceApps(_ udid: String) async {
        do {
            let list = try await engine.call("installed_apps", ["udid": udid]) as? [[String: Any]] ?? []
            deviceApps[udid] = list.map(DeviceApp.init)
        } catch {
            showToast(error.localizedDescription)
        }
    }

    /// Turns on "Show this iPhone when on Wi-Fi" for a phone plugged in by USB, and keeps its pairing, so it can
    /// be refreshed without the cable from then on.
    func enableWifi(_ udid: String) async {
        let name = devices.first { $0.udid == udid }?.name ?? "the phone"
        do {
            try await engine.call("enable_wifi", ["udid": udid])
            log("Turned on Wi-Fi", "for \(name)", ok: true)
            showToast("Wi-Fi is on. You can unplug \(name) now.")
            await reloadDevices()
        } catch {
            showToast(error.localizedDescription)
        }
    }

    /// Deletes the pairing Sideport saved for a phone, so it's no longer reached directly over Wi-Fi.
    func forgetPairing(_ udid: String) async {
        let name = devices.first { $0.udid == udid }?.name ?? "the phone"
        do {
            try await engine.call("forget_pairing", ["udid": udid])
            log("Forgot the pairing", "for \(name)", ok: true)
            showToast("Sideport will only reach \(name) through macOS now.")
            await reloadDevices()
        } catch {
            showToast(error.localizedDescription)
        }
    }

    // MARK: - Taking apps off the phone

    /// Starts the countdown to deleting an app from a phone. `replacement` goes on in its place.
    func takeOff(name: String, bundleId: String, from udid: String, replacement: LibraryApp? = nil) {
        guard !leaving.contains(where: { $0.bundleId == bundleId && $0.udid == udid }) else { return }
        let item = Leaving(name: name, udid: udid, bundleId: bundleId, replacement: replacement?.displayName)
        leaving.append(item)
        Task {
            try? await Task.sleep(nanoseconds: UInt64(Leaving.seconds * 1_000_000_000))
            // Gone from the list if the person kept it.
            guard leaving.contains(where: { $0.id == item.id }) else { return }
            leaving.removeAll { $0.id == item.id }
            if let replacement {
                swaps[replacement.id] = (bundleId, name)
                install(replacement)
            } else {
                enqueue { [weak self] in await self?.uninstall(name: name, bundleId: bundleId, from: udid) }
            }
        }
    }

    func keep(_ item: Leaving) {
        leaving.removeAll { $0.id == item.id }
        showToast("Kept \(item.name).")
    }

    private func uninstall(name: String, bundleId: String, from udid: String) async {
        do {
            try await engine.call("uninstall", ["udid": udid, "bundle_id": bundleId])
            markOffPhone(bundleId: bundleId, udid: udid)
            log("Took \(name) off", "from \(devices.first { $0.udid == udid }?.name ?? "the phone")", ok: true)
            showToast("\(name) is off the phone.")
            await loadDeviceApps(udid)
        } catch {
            log("\(name) is still on the phone", error.localizedDescription, ok: false)
            showToast("Couldn't take \(name) off, so it's still on the phone. Check the connection and try again.")
        }
    }

    private func markOffPhone(bundleId: String, udid: String) {
        for i in library.indices where library[i].installedBundleId == bundleId && library[i].deviceUDID == udid {
            library[i].markOffPhone()
        }
        deviceApps[udid]?.removeAll { $0.bundleId == bundleId }
        saveLibrary()
    }

    /// True when a free Apple ID has no room for another app on this phone.
    func isFull(_ udid: String?) -> Bool {
        guard appIdQuota != nil, let udid, let apps = deviceApps[udid] else { return false }
        return apps.filter(\.sideloaded).count >= Store.freeAppLimit
    }

    /// The app that was agreed to come off for this one, if it still has to. Never for an app that's already on
    /// the phone: it has its own place, and an old choice mustn't take anything off later.
    func swapTarget(_ app: LibraryApp, on udid: String) -> String? {
        guard !app.isInstalled, isFull(udid), let old = swaps[app.id]?.bundleId,
              deviceApps[udid]?.contains(where: { $0.bundleId == old }) == true else { return nil }
        return old
    }

    /// What could come off a phone to make room: soonest to stop opening first.
    func swapChoices(_ udid: String) -> [(app: DeviceApp, ends: Date?)] {
        (deviceApps[udid] ?? []).filter(\.sideloaded)
            .map { a in (app: a, ends: library.first { $0.installedBundleId == a.bundleId && $0.deviceUDID == udid }?.expires) }
            .sorted { ($0.ends ?? .distantFuture) < ($1.ends ?? .distantFuture) }
    }

    var currentAccount: AccountInfo? { accounts.first { $0.selected } ?? accounts.first }

    func reloadAccounts() async {
        if let list = try? await engine.call("accounts") as? [[String: Any]] {
            accounts = list.map(AccountInfo.init)
            accountsLoaded = true
        }
    }

    /// The free account's App IDs left this week (nil for a paid account, or when it can't be read).
    func reloadQuota() async {
        guard let email = currentAccount?.email,
              let r = try? await engine.call("app_id_quota", ["email": email]) as? [String: Any],
              let available = r["available"] as? Int, let max = r["max"] as? Int else {
            appIdQuota = nil
            return
        }
        appIdQuota = AppIdQuota(available: available, max: max, nextFree: (r["next_free"] as? String).flatMap(parseDate))
        // The phone's own list counts sideloaded apps Sideport didn't install too.
        if let udid = selectedDeviceUDID,
           let list = try? await engine.call("installed_apps", ["udid": udid]) as? [[String: Any]] {
            deviceApps[udid] = list.map(DeviceApp.init)
        }
    }

    /// Sideloaded apps on the selected phone (they count against a free Apple ID's 3), or nil before its app list
    /// has been read.
    var sideloadedOnPhone: Int? {
        guard let udid = selectedDevice?.udid, let apps = deviceApps[udid] else { return nil }
        return apps.filter(\.sideloaded).count
    }

    func login(email: String, password: String) async throws {
        let list = try await engine.call("login", ["email": email, "password": password, "job": "login"]) as? [[String: Any]] ?? []
        accounts = list.map(AccountInfo.init)
        log("Signed in", email, ok: true)
        Task { await reloadQuota() }
        for i in library.indices where library[i].troubleKind == Trouble.Kind.signIn.rawValue { library[i].clearTrouble() }
        if let t = trouble, library.first(where: { $0.id == t.appId })?.lastError == nil { trouble = nil }
        saveLibrary()
        backgroundCheck()
    }

    func logout(_ email: String) async {
        if let list = try? await engine.call("logout", ["email": email]) as? [[String: Any]] {
            accounts = list.map(AccountInfo.init)
            log("Signed out", email, ok: true)
            await reloadQuota()
        }
    }

    // MARK: - Adding and editing apps

    func inspect(_ path: String) async throws -> IPAInfo {
        let d = try await engine.call("inspect", ["path": path]) as? [String: Any] ?? [:]
        return IPAInfo(d)
    }

    /// Opens the install sheet for a new IPA (or the existing entry for that app, if it's already in the library).
    func add(url: URL) {
        Task {
            do {
                let info = try await inspect(url.path)
                let device = selectedDevice?.udid
                if let existing = library.first(where: { $0.originalBundleId == info.bundleId && (device == nil || $0.deviceUDID == device) }) {
                    var app = existing
                    app.ipaPath = url.path
                    draft = Draft(app: app, info: info, isNew: false)
                    return
                }
                var app = LibraryApp(ipaPath: url.path, originalName: info.name, originalBundleId: info.bundleId,
                                     version: info.version, iconPath: info.icon)
                app.deviceUDID = selectedDevice?.udid
                app.deviceName = selectedDevice?.name
                app.account = currentAccount?.email
                app.options.fileSharing = false
                draft = Draft(app: app, info: info, isNew: true)
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    func edit(_ app: LibraryApp) {
        Task {
            guard let path = app.sourcePath else {
                showToast("The IPA for \(app.displayName) is missing. Drop it in again.")
                return
            }
            do {
                draft = Draft(app: app, info: try await inspect(path), isNew: !app.isInstalled)
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    /// Takes an app out of Sideport's list, and its IPA to the Trash if asked. The copy on the phone isn't touched.
    func remove(_ app: LibraryApp, trashIPA: Bool = false) {
        let index = library.firstIndex { $0.id == app.id }
        library.removeAll { $0.id == app.id }
        let path = standard(app.ipaPath)
        hiddenIPAs.insert(path)
        saveLibrary()
        log("Removed \(app.displayName)", trashIPA ? "and moved its IPA to the Trash" : "from Sideport", ok: true)

        let original = URL(fileURLWithPath: app.ipaPath)
        var trashed: URL?
        let undo: () -> Void = { [weak self] in
            guard let self else { return }
            if let trashed { try? FileManager.default.moveItem(at: trashed, to: original) }
            self.hiddenIPAs.remove(path)
            if !self.library.contains(where: { $0.id == app.id }) {
                self.library.insert(app, at: min(index ?? self.library.count, self.library.count))
            }
            self.saveLibrary()
        }
        if trashIPA, FileManager.default.fileExists(atPath: app.ipaPath) {
            var destination: NSURL?
            do {
                try FileManager.default.trashItem(at: original, resultingItemURL: &destination)
                trashed = destination as URL?
            } catch {
                showToast("Removed \(app.displayName), but its IPA is still in the folder: \(error.localizedDescription)", undo: undo)
                return
            }
        }
        showToast("Removed \(app.displayName).", undo: undo)
    }

    private func standard(_ path: String) -> String { URL(fileURLWithPath: path).standardizedFileURL.path }

    var folderURL: URL { URL(fileURLWithPath: (watchFolder as NSString).expandingTildeInPath) }

    /// Adds IPAs that appeared in the library folder, and points apps at the folder's copy of their IPA.
    private var syncing = false
    func syncFolder() async {
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        let files = ((try? FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "ipa" }
        let known = Set(library.map { standard($0.ipaPath) })
        var changed = false
        for url in files {
            let path = standard(url.path)
            if known.contains(path) || hiddenIPAs.contains(path) { continue }
            guard let info = try? await inspect(path) else { continue }
            // An app already in the library (e.g. imported, pointing at Sideloadly's cache) gets this IPA instead.
            if let i = library.firstIndex(where: { app in
                app.originalBundleId == info.bundleId
                    && (!FileManager.default.fileExists(atPath: app.ipaPath) || app.ipaPath.contains("/Caches/sideloadly/"))
            }) {
                library[i].backupIPAPath = library[i].backupIPAPath ?? library[i].ipaPath
                library[i].ipaPath = path
            } else {
                var app = LibraryApp(ipaPath: path, originalName: info.name, originalBundleId: info.bundleId,
                                     version: info.version, iconPath: info.icon)
                app.account = currentAccount?.email
                library.append(app)
            }
            changed = true
        }
        if changed { saveLibrary() }
    }

    func update(_ app: LibraryApp) {
        hiddenIPAs.remove(standard(app.ipaPath))
        if let i = library.firstIndex(where: { $0.id == app.id }) { library[i] = app } else { library.append(app) }
        saveLibrary()
    }

    // MARK: - Installing

    var isBusy: Bool { !jobs.isEmpty }

    /// The job being worked on now.
    var currentJob: Job? { jobs.first { !$0.isWaiting } ?? jobs.first }

    /// Queues a sign-and-install (or export). Installs run one at a time, since a phone takes one at a time.
    func install(_ app: LibraryApp, exportTo: URL? = nil, exportOnly: Bool = false, byHand: Bool = true) {
        guard !jobs.contains(where: { $0.appId == app.id }) else { return }
        var app = app
        if !exportOnly { app.installAfter = nil }
        update(app)
        stopped = []
        var current = run ?? Run()
        current.total += 1
        current.byHand = current.byHand || byHand
        current.stopping = false
        run = current
        let job = Job(id: UUID().uuidString, appId: app.id, title: app.displayName,
                      kind: exportOnly ? .export : app.isInstalled ? .refresh : .install, stage: Job.waiting)
        jobs.append(job)
        enqueue { [weak self] in await self?.perform(job: job.id, appId: app.id, exportTo: exportTo, exportOnly: exportOnly) }
    }

    /// Finishes the app being worked on, then stops. Stopping halfway through one could leave it half installed.
    func stopAfterCurrent() {
        guard let current = currentJob, run != nil else { return }
        let waiting = jobs.filter { $0.id != current.id }
        guard !waiting.isEmpty else { return }
        run?.stopping = true
        run?.left = waiting.map(\.title)
        jobs.removeAll { $0.id != current.id }
    }

    /// Called as each job ends; wraps up the run after the last one.
    private func finished(_ job: String, _ appId: UUID, ok: Bool) {
        jobs.removeAll { $0.id == job }
        run?.finished += 1
        if ok { run?.done.append(appId) } else { run?.failed.append(appId) }
        guard jobs.isEmpty, let ended = run else { return }
        run = nil
        stopped = ended.left
        if ended.byHand {
            if let first = ended.failed.first {
                // A retry that failed again keeps showing what had already been done.
                let before = trouble?.appId == first ? trouble?.done ?? [] : []
                trouble = TroubleCase(appId: first, done: before + ended.done, swappedOut: swappedOut[first])
                if live, !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }),
                   let app = library.first(where: { $0.id == first }), let t = Trouble(app, quota: appIdQuota) {
                    post(title: t.headline, body: t.nextHead + ".")
                }
            }
        } else {
            for app in library where ended.failed.contains(app.id) { notifyFailure(app) }
        }
        // The phone may already be back by the time a dropped connection is reported.
        if library.contains(where: { ended.failed.contains($0.id) && $0.retryOnConnect == true }) {
            Task {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                backgroundCheck()
            }
        }
    }

    /// Queues installing an app once an App ID comes back.
    func installLater(_ app: LibraryApp, on date: Date) {
        var app = app
        app.installAfter = date
        update(app)
        showToast("\(app.displayName) goes on \(Dates().long(date)), when your iPhone's around.")
    }

    private func enqueue(_ work: @escaping () async -> Void) {
        jobQueue.append(work)
        guard !running else { return }
        running = true
        Task {
            while !jobQueue.isEmpty {
                let next = jobQueue.removeFirst()
                await next()
            }
            running = false
        }
    }

    private func perform(job: String, appId: UUID, exportTo: URL?, exportOnly: Bool) async {
        // Taken out of the list by stopAfterCurrent while it was waiting.
        guard let index = jobs.firstIndex(where: { $0.id == job }) else { return }
        jobs[index].stage = "Starting"
        var ok = false
        defer { finished(job, appId, ok: ok) }
        guard var app = library.first(where: { $0.id == appId }) else { return }
        guard let source = app.sourcePath else {
            fail(&app, "The IPA isn't at \(app.ipaPath) any more. Drop it in again.")
            return
        }
        var options = app.options.engineJSON
        // Keep the ID already on the phone, so a refresh replaces the app and keeps its data.
        if app.options.bundleId.isEmpty, let installed = app.installedBundleId { options["bundle_id"] = installed }

        var args: [String: Any] = ["job": job, "ipa": source, "options": options, "signing": app.signing.rawValue,
                                   "certificate": certificateMode]
        if let email = app.account ?? currentAccount?.email { args["email"] = email }
        if app.signing == .certificate {
            args["cert_files"] = app.certFiles
            if let p = app.profilePath { args["profile"] = p }
        }
        if !exportOnly {
            let udid = app.deviceUDID.flatMap { u in devices.contains { $0.udid == u } ? u : nil } ?? selectedDevice?.udid
            guard let udid else {
                fail(&app, "No device connected. Plug in your iPhone, or turn on its Wi-Fi under Phones and keep it on the same network.")
                return
            }
            args["udid"] = udid
            app.deviceUDID = udid
            app.deviceName = devices.first { $0.udid == udid }?.name ?? app.deviceName
        }
        if let exportTo { args["export"] = exportTo.path }
        if !exportOnly, let udid = args["udid"] as? String, let old = swapTarget(app, on: udid) { args["replace"] = old }

        let started = Date()
        do {
            let r = try await engine.call("install", args) as? [String: Any] ?? [:]
            if !exportOnly {
                app.installedBundleId = r["bundle_id"] as? String ?? app.installedBundleId
                app.installedVersion = r["version"] as? String
                app.lastSigned = Date()
                app.expires = (r["expires"] as? String).flatMap(parseDate) ?? Calendar.current.date(byAdding: .day, value: 7, to: Date())
                app.ipaModifiedAtSign = fileDate(source)
                app.account = args["email"] as? String
            }
            app.clearTrouble()
            if let fresh = try? await inspect(source) {
                app.version = fresh.version
                app.originalName = fresh.name
                app.iconPath = fresh.icon ?? app.iconPath
            }
            ok = true
            if !exportOnly {
                swaps[appId] = nil
                swappedOut[appId] = nil
            }
            update(app)
            let secs = Int(Date().timeIntervalSince(started))
            let what = exportOnly ? "Exported" : "Installed"
            log("\(what) \(app.displayName)", "\(app.version) on \(app.deviceName ?? "device") in \(secs)s", ok: true)
            if exportOnly { showToast("Saved \(app.displayName) as a file.") }
            Task { await reloadQuota() }
        } catch {
            if exportOnly {
                // Nothing about the copy on the phone changed, so its row shouldn't say it did.
                ok = true
                log("Couldn't save \(app.displayName)", error.localizedDescription, ok: false)
                showToast("Couldn't save \(app.displayName): \(error.localizedDescription)")
                return
            }
            await reloadDevices()
            fail(&app, error.localizedDescription)
        }
    }

    private func fail(_ app: inout LibraryApp, _ message: String) {
        let gone = app.deviceUDID.map { u in !devices.contains { $0.udid == u } } ?? devices.isEmpty
        let kind = Trouble.Kind(message: message, phoneGone: gone)
        app.lastError = message
        app.troubleKind = kind.rawValue
        app.lastFailed = Date()
        app.failures = (app.failures ?? 0) + 1
        app.retryOnConnect = kind == .disconnected ? true : nil
        update(app)
        log("\(app.displayName) didn't make it over", message, ok: false)
        if kind == .appIds || kind == .phoneFull { Task { await reloadQuota() } }
    }

    /// Signs an app and saves it as a file, asking where.
    func exportWithPanel(_ app: LibraryApp, then done: () -> Void = {}) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "ipa") ?? .data]
        panel.nameFieldStringValue = "\(app.displayName) (signed).ipa"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        install(app, exportTo: url, exportOnly: true)
        done()
    }

    func fileDate(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    /// True when the IPA on disk is newer than the one last installed (e.g. a fresh Silksong build).
    func hasNewBuild(_ app: LibraryApp) -> Bool {
        guard let signedAt = app.ipaModifiedAtSign, let now = fileDate(app.ipaPath) else { return false }
        return now.timeIntervalSince(signedAt) > 1
    }

    func isConnected(_ app: LibraryApp) -> Bool {
        guard let u = app.deviceUDID else { return selectedDevice != nil }
        return devices.contains { $0.udid == u }
    }

    var appsForSelectedDevice: [LibraryApp] {
        let u = selectedDevice?.udid
        return library
            .filter { u == nil || $0.deviceUDID == nil || $0.deviceUDID == u }
            .sorted { a, b in
                if a.pinned != b.pinned { return a.pinned }
                if a.isInstalled != b.isInstalled { return a.isInstalled }
                if !a.isInstalled { return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending }
                return (a.daysLeft ?? -99) < (b.daysLeft ?? -99)
            }
    }

    /// Installed apps that are running out, expired, or have a newer IPA.
    var dueApps: [LibraryApp] {
        appsForSelectedDevice.filter { app in
            guard app.sourcePath != nil, app.isInstalled else { return false }
            return (app.daysLeft ?? 0) < refreshWhenDaysLeft || hasNewBuild(app)
        }
    }

    /// The headline and main button for the window and the menu bar.
    var week: Week {
        Week(signedIn: !accountsLoaded || !accounts.isEmpty || library.contains { $0.isInstalled && $0.signing != .appleID },
             connected: selectedDevice != nil,
             installed: appsForSelectedDevice.filter(\.isInstalled), due: dueApps,
             job: currentJob, run: run, stopped: stopped)
    }

    func refreshAll(onlyDue: Bool = false) {
        let apps = onlyDue ? dueApps : appsForSelectedDevice.filter { $0.sourcePath != nil && $0.isInstalled }
        if apps.isEmpty {
            showToast(onlyDue ? "Nothing needs refreshing yet." : "There's nothing on the phone to refresh.")
            return
        }
        for app in apps { install(app) }
    }

    private func backgroundCheck() {
        guard live, engineReady, !isBusy else { return }
        // Something the person started and the phone dropped out of: finish it, whatever the automatic setting.
        var due = library.filter { $0.retryOnConnect == true && isConnected($0) && $0.sourcePath != nil && $0.canRetry() }
        if autoRefresh {
            // Only apps that are still signed: an expired one has probably been dropped, and a free Apple ID
            // can only have 3 apps active on a device, so reviving it could just fail. Those are refreshed by hand.
            due += library.filter { app in
                guard app.autoRefresh, isConnected(app), app.sourcePath != nil, app.canRetry(), let days = app.daysLeft else { return false }
                return days > 0 && days < refreshWhenDaysLeft && app.retryOnConnect != true
            }
        }
        for app in due { install(app, byHand: trouble?.appId == app.id) }
        for app in library where app.installAfter.map({ $0 <= Date() }) == true && isConnected(app) { installNow(app) }
        if notify {
            for app in library where (0.000_1..<1).contains(app.daysLeft ?? 99) { notifyExpiry(app) }
        }
    }

    /// An app that was waiting for an App ID. If it needs something taken off first, that's the person's choice.
    private func installNow(_ app: LibraryApp) {
        guard isFull(app.deviceUDID ?? selectedDevice?.udid) else { return install(app, byHand: false) }
        post(once: "room-\(app.id)-\(app.installAfter?.timeIntervalSince1970 ?? 0)", title: "\(app.displayName) can go on now",
               body: "The phone's full, so open Sideport and pick what makes room.")
    }

    private func notifyExpiry(_ app: LibraryApp) {
        guard let notice = Week.notice(app, automatic: autoRefresh) else { return }
        post(once: "notified-\(app.id)-\(app.expires?.timeIntervalSince1970 ?? 0)", title: notice.title, body: notice.body)
    }

    /// Automatic refresh failed. A dropped connection sorts itself out; anything else is worth saying once.
    private func notifyFailure(_ app: LibraryApp) {
        guard let t = Trouble(app, quota: appIdQuota), t.kind.needsPerson || (t.kind == .other && app.failures == 3) else { return }
        post(once: "failed-\(app.id)-\(t.kind.rawValue)-\(app.expires?.timeIntervalSince1970 ?? 0)", title: t.headline, body: t.nextHead + ".")
    }

    /// Sends a notification. One with a key is only ever sent once.
    private func post(once key: String? = nil, title: String, body: String) {
        guard live, notify else { return }
        if let key {
            guard !UserDefaults.standard.bool(forKey: key) else { return }
            UserDefaults.standard.set(true, forKey: key)
        }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: key ?? UUID().uuidString, content: c, trigger: nil))
    }

    // MARK: - Import from Sideloadly

    var sideloadlyDatabase: URL {
        URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/sideloadly/installations.db")
    }

    var canImportSideloadly: Bool { FileManager.default.fileExists(atPath: sideloadlyDatabase.path) }

    /// Adds every app Sideloadly has installed, with its custom name and the bundle ID already on the phone,
    /// so the first refresh from Sideport replaces it in place.
    func importSideloadly() async {
        var db: OpaquePointer?
        guard sqlite3_open_v2(sideloadlyDatabase.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            showToast("Couldn't open Sideloadly's list of apps.")
            return
        }
        defer { sqlite3_close(db) }
        let sql = """
            select i.name, i.final_bundle_id, i.device_udid, i.apple_id, i.last_updated, i.known_ttl, s.nickname, s.stored_name, d.name
            from installations i join stored_files s on s.id = i.ipa_id left join devices d on d.udid = i.device_udid
            where i.deleted_at is null
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        func col(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }

        var added = 0
        let cache = NSHomeDirectory() + "/Library/Caches/sideloadly/"
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZZZZZ"
        while sqlite3_step(stmt) == SQLITE_ROW {
            let name = col(0), finalId = col(1), udid = col(2), appleId = col(3)
            let nickname = col(6), cached = cache + col(7), deviceName = col(8)
            if library.contains(where: { $0.installedBundleId == finalId && $0.deviceUDID == udid }) { continue }
            let original = (watchFolder as NSString).expandingTildeInPath + "/" + nickname
            let path = FileManager.default.fileExists(atPath: original) ? original : cached
            guard let info = try? await inspect(path) else { continue }
            var app = LibraryApp(ipaPath: path, backupIPAPath: cached, originalName: info.name,
                                 originalBundleId: info.bundleId, version: info.version, iconPath: info.icon)
            if !name.isEmpty, !name.hasSuffix(".ipa"), name != info.name { app.options.name = name }
            app.installedBundleId = finalId
            app.deviceUDID = udid
            app.deviceName = deviceName.isEmpty ? nil : deviceName
            app.account = appleId.isEmpty ? currentAccount?.email : appleId
            app.importedFrom = "Sideloadly"
            if let signed = fmt.date(from: col(4)) {
                app.lastSigned = signed
                let ttl = Int(col(5)) ?? 7
                app.expires = Calendar.current.date(byAdding: .day, value: ttl, to: signed)
                app.ipaModifiedAtSign = fileDate(path) == nil ? nil : min(fileDate(path)!, signed)
            }
            app.autoRefresh = (app.daysLeft ?? 0) > 0
            library.append(app)
            added += 1
        }
        saveLibrary()
        log("Imported from Sideloadly", "\(added) app\(added == 1 ? "" : "s")", ok: true)
        showToast(added == 0 ? "Everything from Sideloadly is already here." : "Brought over \(added) app\(added == 1 ? "" : "s") from Sideloadly.")
    }
}
