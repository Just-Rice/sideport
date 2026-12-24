import SwiftUI
import UniformTypeIdentifiers

/// The main screen: every app on the phone as a bar that ends on the day it stops opening.
struct WeekView: View {
    @EnvironmentObject var store: Store
    @Binding var signingIn: Bool
    @State private var search = ""

    private var installed: [LibraryApp] { store.appsForSelectedDevice.filter(\.isInstalled) }
    private var inFolder: [LibraryApp] { store.appsForSelectedDevice.filter { !$0.isInstalled } }

    var body: some View {
        // Redrawn each minute, so bars and "tomorrow" stay true in a window that's left open.
        TimelineView(.everyMinute) { _ in
            GeometryReader { g in
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        headline
                        if installed.isEmpty {
                            if inFolder.isEmpty { EmptyWeek() } else { firstApp }
                        } else {
                            bars
                        }
                        Spacer(minLength: 0)
                        if !inFolder.isEmpty || store.appIdQuota != nil { footer }
                    }
                    .padding(.horizontal, Look.margin)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                    .frame(minHeight: g.size.height, alignment: .top)
                }
            }
        }
    }

    // MARK: Headline and main button

    @ViewBuilder private var headline: some View {
        let week = store.week
        // With nothing anywhere, the empty week below is the headline.
        if !(installed.isEmpty && inFolder.isEmpty && week.job == nil && week.signedIn) {
            HStack(alignment: .bottom, spacing: 40) {
                Text(installed.isEmpty && week.job == nil && week.signedIn ? "Nothing on your phone yet." : week.headline)
                    .headline(48)
                    .frame(maxWidth: .infinity, alignment: .leading)
                WeekButton(action: week.action, signIn: { signingIn = true }, height: 52, minWidth: 210)
            }
        }
    }

    private var firstApp: some View {
        Text("Pick one from your folder below and Sideport signs it, puts it on your iPhone and renews it every week.")
            .font(.system(size: 16)).foregroundStyle(Look.quiet)
    }

    // MARK: Bars

    private var bars: some View {
        let timeline = Timeline(apps: installed)
        return VStack(alignment: .leading, spacing: 24) {
            ForEach(installed) { app in AppBar(app: app, timeline: timeline) }
        }
        .padding(.top, 38)
        .background(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(timeline.columns.indices, id: \.self) { i in
                    let column = timeline.columns[i]
                    HStack(alignment: .top, spacing: 8) {
                        Rectangle().fill(Look.line).frame(width: 1)
                        Text(column.label)
                            .font(.system(size: 13, weight: column.isNow ? .bold : .regular))
                            .foregroundStyle(column.isNow ? Look.ink : Look.quiet)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .accessibilityHidden(true)
        }
    }

    // MARK: Folder and limits

    private var footer: some View {
        VStack(spacing: 18) {
            Rule(strong: true)
            HStack(alignment: .top, spacing: 48) {
                folder.frame(maxWidth: .infinity, alignment: .topLeading)
                if let quota = store.appIdQuota { limits(quota).frame(maxWidth: .infinity, alignment: .topLeading) }
            }
        }
    }

    @ViewBuilder private var folder: some View {
        let shown = search.isEmpty ? inFolder : inFolder.filter {
            $0.displayName.localizedCaseInsensitiveContains(search) || $0.originalBundleId.localizedCaseInsensitiveContains(search)
        }
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                FolderMenu(empty: inFolder.isEmpty)
                Spacer()
                if inFolder.count > 8 {
                    TextField("Find an app", text: $search).textFieldStyle(.roundedBorder).frame(width: 150)
                }
            }
            ForEach(shown) { app in FolderRow(app: app) }
            if shown.isEmpty && !search.isEmpty {
                Text("No app called \u{201C}\(search)\u{201D} in the folder.").font(.system(size: 14)).foregroundStyle(Look.quiet).padding(.top, 8)
            }
        }
    }

    private func limits(_ quota: AppIdQuota) -> some View {
        HStack(alignment: .top, spacing: 40) {
            if let used = store.sideloadedOnPhone {
                limit("\(used) of \(Store.freeAppLimit)", "apps on the phone, the most a free Apple ID allows")
            }
            limit("\(quota.available) of \(quota.max)", "App IDs left" + (Limits.back(quota).map { ", one back \($0)" } ?? ""))
                .help("Each new app, and each extension it keeps, uses an App ID for a week. Refreshing an app you already have doesn't.")
        }
    }

    private func limit(_ number: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(number).font(.system(size: 36, weight: .bold)).tracking(-1).foregroundStyle(Look.ink).monospacedDigit()
            Text(text).font(.system(size: 13)).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The main button, the same one in the window and the menu bar.
struct WeekButton: View {
    @EnvironmentObject var store: Store
    var action: Week.Action
    var signIn: () -> Void
    var height: CGFloat
    var minWidth: CGFloat = 0
    var fill = false

    var body: some View {
        switch action {
        case .signIn: button("Sign in", .hot, signIn)
        case .refresh(let n): button("Refresh \(n)", .hot) { store.refreshAll(onlyDue: true) }
        case .refreshAll: button("Refresh all anyway", .soft) { store.refreshAll() }
        case .stop(let name): button("Stop after \(name)", .soft) { store.stopAfterCurrent() }
        case .wait(let text): button(text, .soft) {}.disabled(true)
        case .plugIn: button("Plug in your iPhone", .soft) {}.disabled(true)
        case .none: EmptyView()
        }
    }

    private func button(_ title: String, _ kind: BigButton.Kind, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Text(title).frame(maxWidth: fill ? .infinity : nil) }
            .buttonStyle(BigButton(kind: kind, height: height, minWidth: minWidth))
    }
}

struct AppBar: View {
    @EnvironmentObject var store: Store
    var app: LibraryApp
    var timeline: Timeline

    var body: some View {
        let job = store.jobs.first { $0.appId == app.id }
        let note = job.map { (text: $0.note(wifi: store.selectedDevice?.wifi == true), hot: true) }
            ?? Week.note(app, newBuild: store.hasNewBuild(app), dueWithin: store.refreshWhenDaysLeft)
        let end = app.expires.map { Dates().short($0) } ?? "Not signed yet"
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(app.displayName).font(.system(size: 20, weight: .semibold)).foregroundStyle(Look.ink)
                    .padding(.trailing, 4).background(Look.paper)
                Text(note.text).font(.system(size: 14)).foregroundStyle(note.hot ? Look.hotInk : Look.quiet)
                    .padding(.horizontal, 4).background(Look.paper)
                if job == nil && app.lastError != nil {
                    Button("What happened") { store.trouble = Store.TroubleCase(appId: app.id) }.buttonStyle(TextButton()).background(Look.paper)
                }
                Spacer()
                AppMenu(app: app).background(Look.paper)
            }
            .lineLimit(1)
            .padding(.leading, 8)
            DayBar(reach: timeline.reach(app.expires), label: end, hot: note.hot)
                .accessibilityElement()
                .accessibilityLabel("\(app.displayName) opens until \(end)")
        }
        .contextMenu { AppActions(app: app) }
    }
}

struct AppMenu: View {
    var app: LibraryApp
    var body: some View {
        Menu { AppActions(app: app) } label: {
            Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)).frame(width: 28, height: 24)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More for \(app.displayName)")
    }
}

/// Everything that can be done to one app.
struct AppActions: View {
    @EnvironmentObject var store: Store
    var app: LibraryApp

    var body: some View {
        let busy = store.jobs.contains { $0.appId == app.id }
        if app.isInstalled {
            Button("Refresh") { store.install(app) }.disabled(busy || app.sourcePath == nil || !store.isConnected(app))
        }
        Button(app.isInstalled ? "Change\u{2026}" : "Install\u{2026}") { store.edit(app) }.disabled(busy)
        Button("Save as a File\u{2026}") { store.exportWithPanel(app) }.disabled(busy || app.sourcePath == nil)
        Button("Show IPA in Finder") {
            if let p = app.sourcePath { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }
        }
        .disabled(app.sourcePath == nil)
        Divider()
        if app.isInstalled { Toggle("Refresh Automatically", isOn: binding(\.autoRefresh)) }
        Toggle("Keep at the Top", isOn: binding(\.pinned))
        Divider()
        if let udid = app.deviceUDID, let id = app.installedBundleId {
            Button("Take Off the Phone") { store.takeOff(name: app.displayName, bundleId: id, from: udid) }
                .disabled(busy || !store.isConnected(app))
        }
        Button("Remove from Sideport") { store.remove(app) }.disabled(busy)
        if FileManager.default.fileExists(atPath: app.ipaPath) {
            Button("Remove and Move the IPA to the Trash") { store.remove(app, trashIPA: true) }.disabled(busy)
        }
    }

    private func binding(_ key: WritableKeyPath<LibraryApp, Bool>) -> Binding<Bool> {
        Binding(get: { app[keyPath: key] }, set: { v in var a = app; a[keyPath: key] = v; store.update(a) })
    }
}

/// An IPA in the library folder that isn't on the phone.
struct FolderRow: View {
    @EnvironmentObject var store: Store
    var app: LibraryApp

    var body: some View {
        let job = store.jobs.first { $0.appId == app.id }
        HStack(spacing: 14) {
            Text(app.displayName).font(.system(size: 16)).foregroundStyle(Look.ink)
            if let note = note(job) { Text(note.0).font(.system(size: 13)).foregroundStyle(note.1 ? Look.hotInk : Look.quiet) }
            Spacer()
            if job == nil {
                if app.lastError != nil {
                    Button("What happened") { store.trouble = Store.TroubleCase(appId: app.id) }.buttonStyle(TextButton())
                }
                if app.installAfter != nil {
                    Button("Cancel that") { cancelWait() }.buttonStyle(TextButton())
                }
                Button(app.installAfter != nil ? "Install now" : store.isFull(app.deviceUDID ?? store.selectedDevice?.udid) ? "Swap in" : "Install") { store.edit(app) }
                    .buttonStyle(TextButton())
                    .accessibilityLabel("Install \(app.displayName)")
            }
            AppMenu(app: app)
        }
        .lineLimit(1)
        .frame(minHeight: 40)
        .contextMenu { AppActions(app: app) }
    }

    private func note(_ job: Job?) -> (String, Bool)? {
        if let job { return (job.note(wifi: store.selectedDevice?.wifi == true), true) }
        if app.sourcePath == nil { return ("Its IPA is missing", true) }
        if let date = app.installAfter { return (date <= Date() ? "Can go on now" : "Goes on \(Dates().long(date))", false) }
        return Trouble(app).map { ($0.note, true) }
    }

    private func cancelWait() {
        var a = app
        a.installAfter = nil
        store.update(a)
    }
}

/// Says where the folder list comes from, and opens or changes it.
struct FolderMenu: View {
    @EnvironmentObject var store: Store
    var empty: Bool

    var body: some View {
        let name = (store.watchFolder as NSString).lastPathComponent
        Menu {
            Button("Show in Finder") { NSWorkspace.shared.open(store.folderURL) }
            Button("Choose Another Folder\u{2026}") {
                if let url = pickFiles(types: [], directories: true, message: "Choose the folder where you keep your IPAs").first { store.watchFolder = url.path }
            }
        } label: {
            Text(empty ? "Everything in your \(name) folder is on the phone" : "In your \(name) folder, not on the phone").font(.system(size: 14))
        }
        .menuStyle(.borderlessButton)
        .tint(Look.quiet)
        .fixedSize()
        .padding(.leading, -3)
        .help("Every IPA in \((store.watchFolder as NSString).abbreviatingWithTildeInPath) shows up here")
    }
}

struct EmptyWeek: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Notice(title: "An empty week",
               text: store.canImportSideloadly
                ? "Drop an IPA anywhere in this window. Or bring your apps over from Sideloadly, with their names and saves kept."
                : "Drop an IPA anywhere in this window. Sideport signs it, puts it on your iPhone and renews it every week.") {
            Blocks(count: 7, filled: 0)
        } actions: {
            Button("Choose an IPA") {
                for url in pickFiles(types: ["ipa"], multiple: true) { store.add(url: url) }
            }
            .buttonStyle(BigButton(kind: .ink, height: 48))
            if store.canImportSideloadly {
                Button("Bring them over") { Task { await store.importSideloadly() } }.buttonStyle(BigButton(kind: .outline, height: 48))
            }
        }
        .padding(.top, 40)
    }
}

/// The countdown before an app is deleted from the phone.
struct LeavingNotice: View {
    @EnvironmentObject var store: Store
    var item: Leaving

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let left = max(0, item.deadline.timeIntervalSince(context.date))
            let seconds = Int(left.rounded(.up))
            Notice(title: "\(item.name) comes off in \(seconds) second\(seconds == 1 ? "" : "s")",
                   text: item.replacement.map { "\($0) takes its place. What's saved in \(item.name) goes too, so there's time to change your mind." }
                    ?? "What's saved in it goes too, so there's time to change your mind.") {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Look.line)
                        Rectangle().fill(Look.hot).frame(width: g.size.width * left / Leaving.seconds)
                    }
                }
            } actions: {
                Button("Keep \(item.name)") { store.keep(item) }.buttonStyle(BigButton(kind: .ink, height: 44)).keyboardShortcut(.cancelAction)
            }
        }
    }
}
