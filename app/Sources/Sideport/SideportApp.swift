import SwiftUI

@main
struct SideportApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = Store.shared

    var body: some Scene {
        WindowGroup("Sideport", id: "main") {
            RootView().environmentObject(store)
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .onOpenURL { url in if url.pathExtension.lowercased() == "ipa" { store.add(url: url) } }
        }
        .handlesExternalEvents(matching: ["*"])
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1120, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add an App\u{2026}") { chooseIPAs(store) }.keyboardShortcut("o")
            }
            CommandMenu("Apps") {
                Button("Refresh What's Due") { store.refreshAll(onlyDue: true) }.keyboardShortcut("r")
                Button("Refresh All") { store.refreshAll() }.keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Stop After This App") { store.stopAfterCurrent() }.keyboardShortcut(".").disabled(store.jobs.count < 2)
                Divider()
                Button("Bring Apps Over from Sideloadly") { Task { await store.importSideloadly() } }.disabled(!store.canImportSideloadly)
            }
        }

        Settings {
            SettingsView().environmentObject(store)
        }

        MenuBarExtra {
            MenuBarPanel().environmentObject(store)
        } label: {
            HStack {
                Image(nsImage: MenuBarGlyph.image)
                if !store.dueApps.isEmpty { Text("\(store.dueApps.count)") }
            }
            .accessibilityLabel("Sideport, \(store.week.headline)")
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
func chooseIPAs(_ store: Store) {
    for url in pickFiles(types: ["ipa"], multiple: true) { store.add(url: url) }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }

    // Double-clicked IPAs, or IPAs dropped on the Dock icon, open the install sheet.
    @MainActor func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.pathExtension.lowercased() == "ipa" { Store.shared.add(url: url) }
    }

    // Closing the window keeps Sideport in the menu bar, so automatic refresh keeps working.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @MainActor func applicationWillTerminate(_ notification: Notification) {
        Store.shared.engine.stop()
    }
}

enum Page { case week, phones, account, history }

/// The window: one header that never moves, and the page under it.
struct RootView: View {
    @EnvironmentObject var store: Store
    @State var page = Page.week
    @State private var signingIn = false
    @State private var dropping = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: 0) {
            Header(page: $page)
            ForEach(store.leaving) { item in
                VStack(spacing: 24) {
                    LeavingNotice(item: item)
                    Rule(strong: true)
                }
                .padding(.horizontal, Look.margin)
                .padding(.vertical, 12)
                .transition(.opacity)
            }
            Group {
                switch page {
                case .week: WeekView(signingIn: $signingIn)
                case .phones: PhonesView()
                case .account: AccountView(signingIn: $signingIn)
                case .history: HistoryView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 860, minHeight: 600)
        .background(Look.paper)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .bottom) { ToastView() }
        .overlay {
            if dropping { Rectangle().strokeBorder(Look.hot, lineWidth: 6).ignoresSafeArea().allowsHitTesting(false) }
        }
        .animation(still ? nil : .spring(response: 0.4, dampingFraction: 0.9), value: store.leaving)
        .onDrop(of: [.fileURL], isTargeted: $dropping) { drop($0) }
        .sheet(item: $store.draft) { d in InstallSheet(draft: d).environmentObject(store) }
        .sheet(item: trouble) { t in TroubleView(item: t, signIn: { signingIn = true }).environmentObject(store) }
        .sheet(isPresented: $signingIn) { LoginSheet().environmentObject(store) }
        .sheet(item: Binding(get: { store.signingIn && store.prompt?.kind == "two_factor" ? nil : store.prompt },
                             set: { if $0 == nil && !store.signingIn { store.prompt = nil } })) { p in
            PromptSheet(prompt: p).environmentObject(store)
        }
        .alert("Sideport can't run", isPresented: .constant(store.engineError != nil)) {
            Button("Quit") { NSApp.terminate(nil) }
        } message: {
            Text(store.engineError ?? "")
        }
    }

    /// Waits for any other sheet to close, since a window shows one at a time.
    private var trouble: Binding<Store.TroubleCase?> {
        Binding(get: { store.draft == nil && !signingIn && store.prompt == nil ? store.trouble : nil },
                set: { if $0 == nil && store.prompt == nil { store.trouble = nil } })
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    if url.pathExtension.lowercased() == "ipa" {
                        store.add(url: url)
                    } else {
                        store.showToast("\(url.lastPathComponent) isn't an IPA, so Sideport can't install it.")
                    }
                }
            }
        }
        return !providers.isEmpty
    }
}

struct Header: View {
    @EnvironmentObject var store: Store
    @Binding var page: Page

    var body: some View {
        HStack(spacing: 26) {
            tab("Sideport", .week).help("Back to the week")
            Spacer()
            PhoneMenu(page: $page)
            Button("Add an app") { chooseIPAs(store) }.buttonStyle(TextButton())
            tab("Apple ID", .account)
            tab("History", .history)
        }
        // Clears the window's close, minimise and zoom buttons, which sit over the top left corner.
        .padding(.top, 30)
        .padding(.bottom, 14)
        .padding(.horizontal, Look.margin)
    }

    private func tab(_ title: String, _ to: Page) -> some View {
        Button(title) { page = to }
            .buttonStyle(TextButton())
            .overlay(alignment: .bottom) {
                if page == to && to != .week { Rectangle().fill(Look.ink).frame(height: 2) }
            }
            .accessibilityAddTraits(page == to ? .isSelected : [])
    }
}

/// Which phone Sideport is working with, and how it's connected.
struct PhoneMenu: View {
    @EnvironmentObject var store: Store
    @Binding var page: Page

    var body: some View {
        Menu {
            ForEach(store.devices) { d in
                Button {
                    store.selectedDeviceUDID = d.udid
                } label: {
                    if d.udid == store.selectedDevice?.udid { Label(d.where, systemImage: "checkmark") } else { Text(d.where) }
                }
            }
            if !store.devices.isEmpty { Divider() }
            Button("Phones and What's on Them") { page = .phones }
        } label: {
            Text(store.selectedDevice?.where ?? "No iPhone connected").font(.system(size: 14)).lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
}

extension DeviceInfo {
    /// "Sam's iPhone, on USB"
    var `where`: String { "\(name), on \(wifi ? "Wi-Fi" : "USB")" }
}

struct ToastView: View {
    @EnvironmentObject var store: Store
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            if let toast = store.toast {
                HStack(spacing: 18) {
                    Text(toast.text).font(.system(size: 14, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    if let undo = toast.undo {
                        Button("Undo") {
                            undo()
                            store.toast = nil
                        }
                        .buttonStyle(TextButton(color: Look.onInk))
                        .underline()
                    }
                }
                .foregroundStyle(Look.onInk)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .background(Look.ink, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .frame(maxWidth: 620)
                .padding(.bottom, 24)
                .transition(still ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: store.toast)
    }
}

// MARK: - Menu bar

/// Three bars of different lengths, the app's own picture, as a template image so macOS colours it.
enum MenuBarGlyph {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 16), flipped: true) { _ in
            NSColor.black.setFill()
            for (i, width) in [7.0, 12.0, 16.0].enumerated() {
                let bar = EndBar(radius: 1.5).path(in: CGRect(x: 1, y: 1.5 + Double(i) * 5, width: width, height: 3))
                let context = NSGraphicsContext.current?.cgContext
                context?.addPath(bar.cgPath)
                context?.fillPath()
            }
            return true
        }
        image.isTemplate = true
        return image
    }()
}

/// The panel under the menu bar icon: the week at a glance, and the one thing to do about it.
struct MenuBarPanel: View {
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let week = store.week
        let shown = store.appsForSelectedDevice.filter(\.isInstalled)
        let timeline = Timeline(apps: shown)
        VStack(alignment: .leading, spacing: 18) {
            Text(shown.isEmpty && week.job == nil && week.signedIn ? "Nothing on your phone yet." : week.headline).headline(24)
            if !shown.isEmpty {
                VStack(spacing: 12) {
                    ForEach(shown.prefix(6)) { app in row(app, timeline) }
                }
                if shown.count > 6 {
                    Text("and \(shown.count - 6) more").font(.system(size: 13)).foregroundStyle(Look.quiet)
                }
            }
            if let item = store.leaving.first {
                HStack {
                    Text("\(item.name) is about to come off").font(.system(size: 13)).foregroundStyle(Look.ink)
                    Spacer()
                    Button("Keep it") { store.keep(item) }.buttonStyle(TextButton())
                }
            }
            HStack(spacing: 10) {
                WeekButton(action: week.action, signIn: open, height: 40, fill: true)
                Button("Open", action: open).buttonStyle(BigButton(kind: .outline, height: 40))
            }
        }
        .padding(20)
        .frame(width: 340)
        .background(Look.paper)
    }

    private func row(_ app: LibraryApp, _ timeline: Timeline) -> some View {
        let job = store.jobs.first { $0.appId == app.id }
        let newBuild = store.hasNewBuild(app)
        let note = Week.note(app, newBuild: newBuild, dueWithin: store.refreshWhenDaysLeft)
        let hot = job != nil || note.hot
        let left = app.daysLeft ?? 0
        let text = job.map { $0.isWaiting ? "Up next" : $0.stage == "Installing" ? "\(Int($0.percent))%" : "Working" }
            ?? (app.lastError != nil ? "Didn't work" : left <= 0 ? "Stopped" : newBuild && left >= store.refreshWhenDaysLeft ? "New build" : Dates().short(app.expires!))
        return HStack(spacing: 12) {
            Text(app.displayName).font(.system(size: 14, weight: .semibold)).foregroundStyle(Look.ink).frame(width: 84, alignment: .leading)
            GeometryReader { g in
                EndBar(radius: 4).fill(hot ? Look.hot : Look.ink).frame(width: max(3, g.size.width * timeline.reach(app.expires)))
            }
            .frame(height: 14)
            Text(text).font(.system(size: 13)).foregroundStyle(hot ? Look.hotInk : Look.quiet).frame(width: 72, alignment: .trailing).monospacedDigit()
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(app.displayName). \(job?.note(wifi: store.selectedDevice?.wifi == true) ?? note.text)")
    }

    private func open() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) }) {
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: "main")
        }
    }
}
