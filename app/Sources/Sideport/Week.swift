import Foundation

// What the week looks like and what Sideport says about it. No SwiftUI and no Store here, so it can be tested.

/// Dates the way Sideport writes them everywhere: "Wed 23", "Fri 25 Dec", "tomorrow at 1 pm".
struct Dates {
    var now = Date()
    var calendar = Calendar.current

    private func text(_ date: Date, _ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = format
        return f.string(from: date)
    }

    func daysAway(_ date: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }

    /// "Wed 23", or "3 Dec 2027" when it's too far away for a weekday to mean anything.
    func short(_ date: Date) -> String { abs(daysAway(date)) > 30 ? text(date, "d MMM yyyy") : text(date, "EEE d") }

    /// "Fri 25 Dec"
    func long(_ date: Date) -> String { abs(daysAway(date)) > 30 ? text(date, "d MMM yyyy") : text(date, "EEE d MMM") }

    /// "today", "tomorrow", "Monday", then "Tue 29 Dec" once a weekday alone would be ambiguous.
    func spoken(_ date: Date) -> String {
        switch daysAway(date) {
        case 0: return "today"
        case 1: return "tomorrow"
        case -1: return "yesterday"
        case 2...6: return text(date, "EEEE")
        default: return long(date)
        }
    }

    func time(_ date: Date) -> String {
        text(date, calendar.component(.minute, from: date) == 0 ? "h a" : "h:mm a").lowercased()
    }

    func month(_ date: Date) -> String { text(date, "MMM") }
}

/// The columns behind the bars: seven days, or twelve months when everything is signed for a year (a paid account).
struct Timeline {
    struct Column: Equatable { var label: String; var isNow: Bool }

    var columns: [Column]
    var start: Date
    var end: Date

    init(apps: [LibraryApp], dates: Dates = Dates()) {
        let signed = apps.filter { $0.expires != nil }
        let long = !signed.isEmpty && signed.allSatisfy { app in
            app.expires!.timeIntervalSince(app.lastSigned ?? dates.now) > 31 * 86_400
        }
        let cal = dates.calendar
        if long {
            start = cal.date(from: cal.dateComponents([.year, .month], from: dates.now))!
            end = cal.date(byAdding: .month, value: 12, to: start)!
            let first = start
            columns = (0..<12).map { i in
                Column(label: dates.month(cal.date(byAdding: .month, value: i, to: first)!), isNow: i == 0)
            }
        } else {
            start = cal.startOfDay(for: dates.now)
            end = cal.date(byAdding: .day, value: 7, to: start)!
            let first = start
            columns = (0..<7).map { i in
                Column(label: i == 0 ? "Today" : dates.short(cal.date(byAdding: .day, value: i, to: first)!), isNow: i == 0)
            }
        }
    }

    /// How far across the columns a bar ending on `date` reaches, 0 to 1.
    func reach(_ date: Date?, now: Date = Date()) -> Double {
        guard let date, date > now else { return 0 }
        return min(1, max(0, date.timeIntervalSince(start) / end.timeIntervalSince(start)))
    }
}

/// A free Apple ID's limits, worded the same way on every screen.
enum Limits {
    static func appsOnPhone(_ used: Int) -> String { "\(used) of \(Store.freeAppLimit) apps on the phone" }

    static func appIds(_ q: AppIdQuota, dates: Dates = Dates()) -> String {
        "\(q.available) of \(q.max) App IDs left\(back(q, dates: dates).map { ", one back \($0)" } ?? "")"
    }

    /// When the next App ID comes back, or nil if none are in use.
    static func back(_ q: AppIdQuota, dates: Dates = Dates()) -> String? {
        guard q.available < q.max, let next = q.nextFree else { return nil }
        return next <= dates.now ? "today" : dates.long(next)
    }

    static func cost(_ n: Int, _ q: AppIdQuota, dates: Dates = Dates()) -> String {
        let ids = "\(n) App ID\(n == 1 ? "" : "s")"
        let when = back(q, dates: dates).map { " One back \($0)." } ?? ""
        if n > q.available { return "Needs \(ids), \(q.available) of \(q.max) left.\(when)" }
        return "Uses \(ids), leaves \(q.available - n) of \(q.max).\(when)"
    }
}

/// The headline and the one button next to it.
struct Week {
    enum Action: Equatable { case signIn, refresh(Int), refreshAll, stop(String), wait(String), plugIn, none }

    var dates = Dates()
    var signedIn = true
    var connected = true
    var installed: [LibraryApp] = []
    var due: [LibraryApp] = []
    var job: Job?
    var run: Run?
    /// Names left over from a run the person stopped.
    var stopped: [String] = []

    var headline: String {
        if let job {
            let verb = job.kind == .refresh ? "Refreshing" : job.kind == .install ? "Installing" : "Saving"
            guard let run, run.total > 1 else { return "\(verb) \(job.title)." }
            return "\(verb) \(job.title), \(min(run.finished + 1, run.total)) of \(run.total)."
        }
        if !signedIn { return "Sign in and you're set." }
        if installed.isEmpty { return "An empty week." }
        if !stopped.isEmpty { return stopped.count == 1 ? "Stopped. \(stopped[0]) can wait." : "Stopped. The other \(Week.word(stopped.count)) can wait." }
        if !due.isEmpty { return "\(Week.word(due.count).capitalizedFirst) to refresh, \(afterwards)." }
        guard let next = installed.compactMap(\.expires).filter({ $0 > dates.now }).min() else { return "All set." }
        return "All set. See you \(dates.spoken(next))."
    }

    /// What's left to do once everything due has been refreshed.
    private var afterwards: String {
        let ids = Set(due.map(\.id))
        let next = installed.filter { !ids.contains($0.id) }.compactMap(\.expires).filter { $0 > dates.now }.min()
        guard let next, dates.daysAway(next) < 5 else { return "then a week off" }
        return "then nothing until \(dates.spoken(next))"
    }

    var action: Action {
        if let job {
            if run?.stopping == true { return .wait("Stopping after \(job.title)") }
            if let run, run.finished + 1 < run.total { return .stop(job.title) }
            return .wait("Almost there")
        }
        if !signedIn { return .signIn }
        if installed.isEmpty { return .none }
        if !connected { return .plugIn }
        return due.isEmpty ? .refreshAll : .refresh(due.count)
    }

    static func word(_ n: Int) -> String {
        let words = ["none", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
        return words.indices.contains(n) ? words[n] : "\(n)"
    }

    /// The line next to an app's name, and whether it needs attention.
    static func note(_ app: LibraryApp, newBuild: Bool, dueWithin days: Double, dates: Dates = Dates()) -> (text: String, hot: Bool) {
        if app.sourcePath == nil { return ("Its IPA is missing. Drop it in again", true) }
        if let trouble = Trouble(app, dates: dates) { return (trouble.note, true) }
        guard let end = app.expires else { return ("Refresh it once and its week starts here", true) }
        let left = end.timeIntervalSince(dates.now) / 86_400
        if left <= 0 { return ("Stopped opening \(dates.spoken(end).onDay). Refresh it to bring it back", true) }
        if left < days { return ("Stops opening \(dates.spoken(end)) at \(dates.time(end))", true) }
        if newBuild { return ("A newer build is in your folder", true) }
        return ("Nothing to do", false)
    }

    /// The notification sent the day before an app stops opening.
    static func notice(_ app: LibraryApp, automatic: Bool, dates: Dates = Dates()) -> (title: String, body: String)? {
        guard let end = app.expires, end > dates.now else { return nil }
        let title = "\(app.displayName) stops opening \(dates.spoken(end)) at \(dates.time(end))"
        if app.sourcePath == nil { return (title, "Its IPA is missing. Drop it into Sideport again and it can be refreshed.") }
        if let trouble = Trouble(app, dates: dates), trouble.kind.needsPerson { return (title, trouble.nextHead + ".") }
        guard automatic && app.autoRefresh else { return (title, "Open Sideport and refresh it before then.") }
        let evening = dates.calendar.component(.hour, from: dates.now) >= 17 && dates.daysAway(end) == 1
        return (title, evening ? "Plug your iPhone in tonight and it's sorted before breakfast." : "Plug your iPhone in and it's sorted.")
    }
}

/// Why an app didn't make it onto the phone, in words that say what's safe and what happens next.
struct Trouble: Equatable {
    enum Kind: String {
        case disconnected, signIn, appIds, phoneFull, missingIPA, cancelled, other

        /// Trying again won't help until the person does something.
        var needsPerson: Bool { self != .disconnected && self != .other }

        init(message: String, phoneGone: Bool) {
            let m = message.lowercased()
            func has(_ parts: String...) -> Bool { parts.contains { m.contains($0) } }
            if has("isn't signed in", "sign in again", "sign-in failed") { self = .signIn }
            else if has("cancelled", "no answer within") { self = .cancelled }
            else if has("the ipa isn't at") { self = .missingIPA }
            else if has("free developer profile", "maximum number of installed apps") { self = .phoneFull }
            else if m.contains("app id") && has("maximum", "limit", "too many") { self = .appIds }
            else if phoneGone || has("isn't connected", "no device connected") { self = .disconnected }
            else { self = .other }
        }
    }

    var kind: Kind
    var headline: String
    var why: String
    var nextHead: String
    var next: String
    /// The short version for the app's row.
    var note: String

    init?(_ app: LibraryApp, quota: AppIdQuota? = nil, dates: Dates = Dates()) {
        guard let error = app.lastError else { return nil }
        let name = app.displayName
        let kind = app.troubleKind.flatMap(Kind.init) ?? Kind(message: error, phoneGone: false)
        self.kind = kind

        let end = app.expires.flatMap { $0 > dates.now ? $0 : nil }
        let safe = end.map { "The copy on your phone still opens until \(dates.long($0)), saves and all." }
            ?? (app.isInstalled ? "What's saved in it is still on your phone." : "Nothing on your phone changed.")
        let stillOpens = end.map { ". Still opens until \(dates.short($0))" } ?? ""
        let lost = end == nil ? "" : " Nothing's lost."
        let nudge = end.map { " If it can't, you'll hear from Sideport the day before \(name) stops opening on \(dates.long($0))." } ?? ""

        switch kind {
        case .disconnected:
            headline = "\(name) didn't make it over.\(lost)"
            why = "Sideport lost your iPhone partway. \(safe)"
            nextHead = "Plug it back in and this finishes itself"
            next = "The same Wi-Fi works too.\(nudge)"
            note = "Didn't finish\(stillOpens)"
        case .signIn:
            headline = "Apple wants you to sign in again.\(lost)"
            why = "\(name) needs your Apple ID to be signed. \(safe)"
            nextHead = "Sign in and \(name) can go again"
            next = "Your password only goes to Apple."
            note = "Needs you to sign in again\(stillOpens)"
        case .appIds:
            let back = quota.flatMap { Limits.back($0, dates: dates) }
            headline = "Out of App IDs\(back.map { " until \($0)" } ?? "").\(lost)"
            why = "A free Apple ID can make 10 a week, and \(name) needs a new one. \(safe)"
            nextHead = back.map { "One comes back \($0)" } ?? "They come back a week after they were made"
            next = "Apps already on your phone still refresh as normal, because that costs nothing."
            note = "Waiting for an App ID\(stillOpens)"
        case .phoneFull:
            headline = "The phone's full.\(lost)"
            why = "A free Apple ID can have \(Store.freeAppLimit) apps on a phone at once. \(safe)"
            nextHead = "Take one off to make room"
            next = "Then try \(name) again."
            note = "No room on the phone\(stillOpens)"
        case .missingIPA:
            headline = "\(name)'s IPA has gone missing.\(lost)"
            why = "It isn't where Sideport last saw it. \(safe)"
            nextHead = "Drop the IPA in again"
            next = "Sideport keeps \(name)'s settings and picks up from there."
            note = "Its IPA is missing\(stillOpens)"
        case .cancelled:
            headline = "Stopped before \(name) was signed.\(lost)"
            why = safe
            nextHead = "Try again when you're ready"
            next = "Sideport won't ask again on its own."
            note = "Stopped before it was signed\(stillOpens)"
        case .other:
            headline = "\(name) didn't make it over.\(lost)"
            why = "Something went wrong on the way. \(safe)"
            nextHead = "Try again, it often works the second time"
            next = "Sideport also tries again on its own while your iPhone is around.\(nudge) Copy details has the full error."
            note = "Didn't work\(stillOpens)"
        }
    }
}

extension LibraryApp {
    /// Whether automatic refresh should have another go after a failure. It used to give up after the first one.
    func canRetry(now: Date = Date()) -> Bool {
        guard let lastError else { return true }
        let kind = troubleKind.flatMap(Trouble.Kind.init) ?? Trouble.Kind(message: lastError, phoneGone: false)
        if kind.needsPerson { return false }
        let count = max(1, failures ?? 1)
        // A dropped connection is worth trying as soon as the phone is back, unless it keeps dropping.
        if kind == .disconnected && count <= 3 { return true }
        guard let lastFailed else { return true }
        return now.timeIntervalSince(lastFailed) >= 3600 * min(12, pow(2, Double(count - 1)))
    }

    mutating func clearTrouble() {
        lastError = nil
        troubleKind = nil
        lastFailed = nil
        failures = nil
        retryOnConnect = nil
    }

    /// The app is off the phone. Its IPA and settings stay.
    mutating func markOffPhone() {
        installedBundleId = nil
        installedVersion = nil
        lastSigned = nil
        expires = nil
        ipaModifiedAtSign = nil
        clearTrouble()
    }
}

extension AppOptions {
    /// One line for "How it runs".
    var runsLike: String {
        var s: [String] = []
        if proMotion { s.append("120 Hz") }
        if gameMode { s.append("Game Mode") }
        if removeDeviceLimits { s.append("any device") }
        if lowerMinOS || !minOS.isEmpty { s.append("older iOS") }
        if iPadFullscreen { s.append("full screen on iPad") }
        if liquidGlass { s.append("Liquid Glass") }
        if removeURLSchemes { s.append("no links") }
        return s.isEmpty ? "As it comes" : s.joined(separator: ", ").capitalizedFirst
    }

    var tweaksLine: String {
        var s: [String] = []
        if !tweaks.isEmpty { s.append("\(tweaks.count) tweak\(tweaks.count == 1 ? "" : "s")") }
        if !replaceFiles.isEmpty { s.append("\(replaceFiles.count) replaced file\(replaceFiles.count == 1 ? "" : "s")") }
        return s.isEmpty ? "None" : s.joined(separator: ", ")
    }

    func extrasLine(_ info: IPAInfo, onPhone: Bool = false) -> String {
        let inside = info.extensions.count + (info.hasWatch ? 1 : 0)
        guard inside > 0 else { return "None" }
        let kept = extrasKept(info)
        if kept == 0 { return "Left out" }
        if onPhone { return "\(kept) kept" }
        return "\(kept) kept, \(kept == 1 ? "costs an App ID" : "cost \(kept) App IDs")"
    }

    /// Extensions and Watch apps that stay in, each of which needs an App ID of its own.
    func extrasKept(_ info: IPAInfo) -> Int {
        (removeExtensions ? 0 : info.extensions.count) + (info.hasWatch && !removeWatch ? 1 : 0)
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
    var loweredFirst: String { prefix(1).lowercased() + dropFirst() }

    /// "on Monday", but plain "today" and "yesterday".
    var onDay: String { ["today", "tomorrow", "yesterday"].contains(self) ? self : "on \(self)" }
}
