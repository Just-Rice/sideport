import XCTest
@testable import Sideport

final class WeekTests: XCTestCase {
    let utm = sample("UTM", ends: at("23T13:00"))
    let kodi = sample("Kodi", ends: at("26T09:00"))
    let delta = sample("Delta", ends: at("28T18:30"))

    private func week(_ apps: [LibraryApp], due: [LibraryApp] = []) -> Week { Week(dates: dates, installed: apps, due: due) }

    func testDates() {
        XCTAssertEqual(dates.short(at("23T13:00")), "Wed 23")
        XCTAssertEqual(dates.long(at("25T00:00")), "Fri 25 Dec")
        XCTAssertEqual(dates.spoken(at("23T00:00")), "tomorrow")
        XCTAssertEqual(dates.spoken(at("28T00:00")), "Monday")
        XCTAssertEqual(dates.spoken(at("29T00:00")), "Tue 29 Dec")
        XCTAssertEqual(dates.time(at("23T13:00")), "1 pm")
        XCTAssertEqual(dates.time(at("28T18:30")), "6:30 pm")
    }

    func testTimelineIsAWeekForFreeAccounts() {
        let t = Timeline(apps: [utm, kodi], dates: dates)
        XCTAssertEqual(t.columns.map(\.label), ["Today", "Wed 23", "Thu 24", "Fri 25", "Sat 26", "Sun 27", "Mon 28"])
        XCTAssertEqual(t.reach(at("25T12:00"), now: tuesday), 0.5, accuracy: 0.001)
        XCTAssertEqual(t.reach(at("22T09:00"), now: tuesday), 0, "already over")
        XCTAssertEqual(t.reach(parseDate("2027-06-01T00:00:00Z"), now: tuesday), 1)
        XCTAssertEqual(t.reach(nil, now: tuesday), 0)
    }

    func testTimelineIsAYearForPaidAccounts() {
        let paid = sample("Paid", ends: parseDate("2027-12-01T00:00:00Z"), signed: at("01T00:00"))
        XCTAssertEqual(Timeline(apps: [paid], dates: dates).columns.first?.label, "Dec")
        XCTAssertEqual(Timeline(apps: [paid], dates: dates).columns.count, 12)
        XCTAssertEqual(Timeline(apps: [paid, utm], dates: dates).columns.count, 7, "one weekly app needs the weekly view")
    }

    func testHeadlines() {
        XCTAssertEqual(week([utm, kodi, delta], due: [utm, kodi]).headline, "Two to refresh, then a week off.")
        XCTAssertEqual(week([utm, kodi, delta], due: [utm]).headline, "One to refresh, then nothing until Saturday.")
        XCTAssertEqual(week([kodi, delta]).headline, "All set. See you Saturday.")
        XCTAssertEqual(week([]).headline, "An empty week.")
        var w = week([utm])
        w.signedIn = false
        XCTAssertEqual(w.headline, "Sign in and you're set.")
        XCTAssertEqual(w.action, .signIn)
        w.signedIn = true
        w.stopped = ["Kodi"]
        XCTAssertEqual(w.headline, "Stopped. Kodi can wait.")
    }

    func testRunning() {
        var w = week([utm, kodi], due: [utm, kodi])
        XCTAssertEqual(w.action, .refresh(2))
        w.job = Job(id: "1", title: "UTM")
        w.run = Run(total: 2)
        XCTAssertEqual(w.headline, "Refreshing UTM, 1 of 2.")
        XCTAssertEqual(w.action, .stop("UTM"))
        w.run?.stopping = true
        XCTAssertEqual(w.action, .wait("Stopping after UTM"))
        w.run = Run(total: 2, finished: 1)
        XCTAssertEqual(w.action, .wait("Almost there"))
        w.job = nil
        w.connected = false
        XCTAssertEqual(w.action, .plugIn)
    }

    func testNotes() {
        XCTAssertEqual(Week.note(utm, newBuild: false, dueWithin: 2, dates: dates).text, "Stops opening tomorrow at 1 pm")
        XCTAssertTrue(Week.note(kodi, newBuild: true, dueWithin: 2, dates: dates).hot)
        XCTAssertFalse(Week.note(delta, newBuild: false, dueWithin: 2, dates: dates).hot)
        XCTAssertEqual(Week.note(sample("Old", ends: at("21T10:00")), newBuild: false, dueWithin: 2, dates: dates).text,
                       "Stopped opening yesterday. Refresh it to bring it back")
        var missing = utm
        missing.ipaPath = "/nowhere.ipa"
        XCTAssertEqual(Week.note(missing, newBuild: false, dueWithin: 2, dates: dates).text, "Its IPA is missing. Drop it in again")
    }

    func testNotice() {
        let n = Week.notice(utm, automatic: true, dates: dates)
        XCTAssertEqual(n?.title, "UTM stops opening tomorrow at 1 pm")
        XCTAssertEqual(n?.body, "Plug your iPhone in and it's sorted.")
        var evening = dates
        evening.now = at("22T20:00")
        XCTAssertEqual(Week.notice(utm, automatic: true, dates: evening)?.body, "Plug your iPhone in tonight and it's sorted before breakfast.")
        XCTAssertEqual(Week.notice(utm, automatic: false, dates: dates)?.body, "Open Sideport and refresh it before then.")
        XCTAssertNil(Week.notice(sample("Old", ends: at("21T10:00")), automatic: true, dates: dates))
    }

    func testLimits() {
        let q = AppIdQuota(available: 8, max: 10, nextFree: at("25T08:00"))
        XCTAssertEqual(Limits.appIds(q, dates: dates), "8 of 10 App IDs left, one back Fri 25 Dec")
        XCTAssertEqual(Limits.cost(2, q, dates: dates), "Uses 2 App IDs, leaves 6 of 10. One back Fri 25 Dec.")
        XCTAssertEqual(Limits.cost(1, AppIdQuota(available: 0, max: 10, nextFree: at("25T08:00")), dates: dates),
                       "Needs 1 App ID, 0 of 10 left. One back Fri 25 Dec.")
        XCTAssertEqual(Limits.appIds(AppIdQuota(available: 10, max: 10)), "10 of 10 App IDs left")
    }

    func testTroubleKinds() {
        func kind(_ m: String, gone: Bool = false) -> Trouble.Kind { Trouble.Kind(message: m, phoneGone: gone) }
        XCTAssertEqual(kind("No device connected. Plug in"), .disconnected)
        XCTAssertEqual(kind("socket closed", gone: true), .disconnected)
        XCTAssertEqual(kind("The IPA isn't at /x any more. Drop it in again."), .missingIPA)
        XCTAssertEqual(kind("This device has reached the maximum number of installed apps using a free developer profile"), .phoneFull)
        XCTAssertEqual(kind("Your maximum App ID limit has been reached"), .appIds)
        XCTAssertEqual(kind("something odd"), .other)
    }

    func testTroubleSaysWhatIsSafe() {
        let t = Trouble(fail(utm, "socket closed", phoneGone: true), dates: dates)
        XCTAssertEqual(t?.headline, "UTM didn't make it over. Nothing's lost.")
        XCTAssertEqual(t?.why, "Sideport lost your iPhone partway. The copy on your phone still opens until Wed 23 Dec, saves and all.")
        let new = Trouble(fail(sample("iSH", ends: nil, onPhone: false), "socket closed", phoneGone: true), dates: dates)
        XCTAssertEqual(new?.why, "Sideport lost your iPhone partway. Nothing on your phone changed.")
        XCTAssertNil(Trouble(utm, dates: dates))
    }

    func testRetriesInsteadOfGivingUp() {
        var app = fail(utm, "something odd")
        app.lastFailed = tuesday
        XCTAssertFalse(app.canRetry(now: tuesday.addingTimeInterval(600)))
        XCTAssertTrue(app.canRetry(now: tuesday.addingTimeInterval(3600)))
        app.failures = 3
        XCTAssertFalse(app.canRetry(now: tuesday.addingTimeInterval(3 * 3600)))
        XCTAssertTrue(app.canRetry(now: tuesday.addingTimeInterval(4 * 3600)))
        XCTAssertTrue(fail(utm, "socket closed", phoneGone: true).canRetry())
        XCTAssertFalse(fail(utm, "The IPA isn't at /x any more.").canRetry(now: .distantFuture), "needs the person")
    }

    func testOldLibraryStillLoads() throws {
        let old = """
            [{"id":"0E0C2C7E-3B5B-4B1E-9C55-0B0B5B0B0B0B","ipaPath":"/a.ipa","originalName":"UTM","originalBundleId":"com.utm",
              "version":"4.5","options":{"name":"My UTM"},"signing":"apple_id","certFiles":[],"autoRefresh":true,"pinned":false,
              "installedBundleId":"com.utm.TEAM","lastSigned":"2026-12-16T13:00:00Z","expires":"2026-12-23T13:00:00Z",
              "lastError":"This account isn't signed in"}]
            """
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let app = try XCTUnwrap(d.decode([LibraryApp].self, from: Data(old.utf8)).first)
        XCTAssertEqual(app.displayName, "My UTM")
        XCTAssertEqual(Trouble(app, dates: dates)?.kind, .signIn)
    }
}

@MainActor
final class StoreTests: XCTestCase {
    private let soon = Date().addingTimeInterval(86_400)

    func testStopDropsWhatIsWaiting() {
        let store = sampleStore([sample("UTM", ends: soon), sample("Kodi", ends: soon.addingTimeInterval(60)), sample("Delta", ends: soon.addingTimeInterval(120))])
        store.refreshAll(onlyDue: true)
        XCTAssertEqual(store.run?.total, 3)
        store.stopAfterCurrent()
        XCTAssertEqual(store.jobs.map(\.title), ["UTM"])
        XCTAssertEqual(store.run?.left, ["Kodi", "Delta"])
        XCTAssertEqual(store.week.action, .wait("Stopping after UTM"))
    }

    func testFailureIsExplainedAndTheRestOfTheRunGoesOn() async throws {
        // The engine isn't running here, so every install fails.
        let store = sampleStore([sample("UTM", ends: soon), sample("Kodi", ends: soon.addingTimeInterval(60))])
        store.refreshAll(onlyDue: true)
        for _ in 0..<100 where store.isBusy { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertFalse(store.isBusy)
        XCTAssertNil(store.run)
        XCTAssertEqual(store.trouble?.appId, store.library.first { $0.displayName == "UTM" }?.id)
        XCTAssertEqual(store.library.filter { $0.lastError != nil }.count, 2)
        XCTAssertEqual(store.library.compactMap(\.failures), [1, 1])
    }

    func testKeepingAnApp() async throws {
        let store = sampleStore([sample("UTM", ends: soon)])
        store.takeOff(name: "UTM", bundleId: "test.UTM.TEAM", from: "phone")
        store.takeOff(name: "UTM", bundleId: "test.UTM.TEAM", from: "phone")
        XCTAssertEqual(store.leaving.count, 1)
        XCTAssertTrue(store.library[0].isInstalled)
        store.keep(store.leaving[0])
        try await Task.sleep(nanoseconds: UInt64((Leaving.seconds + 0.5) * 1_000_000_000))
        XCTAssertFalse(store.isBusy)
        XCTAssertTrue(store.library[0].isInstalled)
        XCTAssertTrue(store.activity.isEmpty, "nothing was tried")
    }

    func testUndoRemoving() {
        let store = sampleStore([sample("UTM", ends: soon), sample("Kodi", ends: soon)])
        store.remove(store.library[0])
        XCTAssertEqual(store.library.map(\.displayName), ["Kodi"])
        store.toast?.undo?()
        XCTAssertEqual(store.library.map(\.displayName), ["UTM", "Kodi"])
    }

    func testAnOldSwapChoiceNeverTakesAnAppOff() {
        let apps = ["UTM", "Kodi", "Delta"].map { sample($0, ends: soon) }
        let store = sampleStore(apps + [sample("iSH", ends: nil, onPhone: false)])
        store.appIdQuota = AppIdQuota(available: 8, max: 10)
        var ish = store.library[3]
        XCTAssertNil(store.swapTarget(ish, on: "phone"), "nothing was agreed")
        store.swaps[ish.id] = (bundleId: "test.UTM.TEAM", name: "UTM")
        XCTAssertEqual(store.swapTarget(ish, on: "phone"), "test.UTM.TEAM")
        ish.installedBundleId = "test.iSH.TEAM"
        XCTAssertNil(store.swapTarget(ish, on: "phone"), "it has its own place now")
        ish.installedBundleId = nil
        store.deviceApps["phone"]?.removeAll { $0.name == "Kodi" }
        XCTAssertNil(store.swapTarget(ish, on: "phone"), "there's room already")
    }

    func testFullPhone() {
        let apps = ["UTM", "Kodi", "Delta"].enumerated().map { sample($1, ends: soon.addingTimeInterval(Double(3 - $0) * 86_400)) }
        let store = sampleStore(apps)
        XCTAssertFalse(store.isFull("phone"), "a paid account has no limit")
        store.appIdQuota = AppIdQuota(available: 8, max: 10)
        XCTAssertTrue(store.isFull("phone"))
        XCTAssertEqual(store.swapChoices("phone").map(\.app.name), ["Delta", "Kodi", "UTM"], "soonest to end first")
    }
}
