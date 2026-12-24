import SwiftUI

/// Puts a new IPA on the phone, or changes how one that's already there is signed. The first page is ready to go
/// as it is; everything that can be changed is one step in, with what it's set to written next to it.
struct InstallSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State var draft: Store.Draft
    @State var step: Step?
    /// The app coming off to make room.
    @State private var swap: String?
    @State private var iconDrop = false
    @State private var signingIn = false

    enum Step: String, CaseIterable, Identifiable {
        case look = "Name and icon", runs = "How it runs", tweaks = "Tweaks and files", extras = "Extras inside", signing = "Signed with"
        var id: String { rawValue }
    }

    private var app: Binding<LibraryApp> { $draft.app }
    private var o: Binding<AppOptions> { $draft.app.options }
    private var name: String { draft.app.displayName }
    private var onPhone: Bool { draft.app.isInstalled }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if let step { detail(step) } else { overview }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 36, leading: Look.margin, bottom: 24, trailing: Look.margin))
            }
            Rule()
            footer.padding(.horizontal, Look.margin).padding(.vertical, 20)
        }
        .frame(width: 720, height: 700)
        .background(Look.paper)
        .sheet(isPresented: $signingIn) { LoginSheet().environmentObject(store) }
        .onAppear { swap = swap ?? choices.first?.app.bundleId }
    }

    // MARK: What it takes

    private var phone: DeviceInfo? {
        store.devices.first { $0.udid == draft.app.deviceUDID } ?? store.selectedDevice
    }

    /// Whether one of the free account's 3 apps has to come off first.
    private var needsRoom: Bool { !onPhone && store.isFull(phone?.udid) }

    private var choices: [(app: DeviceApp, ends: Date?)] {
        guard needsRoom, let udid = phone?.udid else { return [] }
        return store.swapChoices(udid)
    }

    private var chosen: DeviceApp? { choices.first { $0.app.bundleId == swap }?.app ?? choices.first?.app }

    /// App IDs a free account uses for this: the app, plus each extension and Watch app that stays in.
    private var cost: Int { 1 + draft.app.options.extrasKept(draft.info) }

    private var quota: AppIdQuota? { draft.app.signing == .appleID && !onPhone ? store.appIdQuota : nil }

    /// When there'll be an App ID for it, if there isn't one now.
    private var waitUntil: Date? {
        guard let quota, cost > quota.available, let next = quota.nextFree, next > Date() else { return nil }
        return next
    }

    private var needsSignIn: Bool { draft.app.signing == .appleID && store.accounts.isEmpty }

    // MARK: First page

    @ViewBuilder private var overview: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text(onPhone ? "Change \(name)" : "Put \(name) on your \(phoneWord)").headline(36)
                Text(intro).font(.system(size: 16)).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            AppIcon(path: draft.app.shownIcon, size: 72, name: name)
        }
        if !choices.isEmpty { room }
        VStack(alignment: .leading, spacing: 0) {
            Text(onPhone ? "What to change" : "Change something first").font(.system(size: 16, weight: .semibold)).foregroundStyle(Look.ink)
                .padding(.bottom, 10)
            ForEach(Step.allCases) { s in
                Rule()
                Button { step = s } label: {
                    HStack(spacing: 16) {
                        Text(s.rawValue).font(.system(size: 16, weight: .semibold)).foregroundStyle(Look.ink)
                        Spacer()
                        Text(summary(s)).font(.system(size: 14)).foregroundStyle(Look.quiet).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Look.quiet)
                    }
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var phoneWord: String { phone?.model.hasPrefix("iPad") == true ? "iPad" : "iPhone" }

    private var intro: String {
        if onPhone { return "Changes go on with the next refresh, or right now. What's saved in it stays." }
        if quota != nil {
            let end = Calendar.current.date(byAdding: .day, value: 7, to: Date())!
            return "It's ready as it is. It opens until \(Dates().long(end))" + (store.autoRefresh && draft.app.autoRefresh ? ", then Sideport renews it." : ", and longer each time you refresh it.")
        }
        return "It's ready as it is."
    }

    private func summary(_ s: Step) -> String {
        switch s {
        case .look: return name
        case .runs: return draft.app.options.runsLike
        case .tweaks: return draft.app.options.tweaksLine
        case .extras: return draft.app.options.extrasLine(draft.info, onPhone: onPhone)
        case .signing: return draft.app.signing == .appleID ? draft.app.account ?? store.currentAccount?.email ?? "Not signed in" : draft.app.signing.label
        }
    }

    /// Which app makes room, when a free Apple ID already has 3 on the phone.
    private var room: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(choices.count) of \(Store.freeAppLimit) apps on the phone. Which one makes room?")
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(Look.ink)
            HStack(spacing: 10) {
                ForEach(choices, id: \.app.bundleId) { choice in card(choice) }
            }
            if let chosen {
                Text("Taking \(chosen.name) off the phone deletes what's saved in it." + (store.library.contains { $0.installedBundleId == chosen.bundleId } ? " Its IPA stays in your folder." : ""))
                    .font(.system(size: 14)).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func card(_ choice: (app: DeviceApp, ends: Date?)) -> some View {
        let on = chosen?.bundleId == choice.app.bundleId
        return Button { swap = choice.app.bundleId } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(choice.app.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(Look.ink)
                    Spacer()
                    Image(systemName: on ? "largecircle.fill.circle" : "circle").font(.system(size: 16)).foregroundStyle(on ? Look.ink : Look.edge)
                }
                Text(choice.ends.map { $0 <= Date() ? "Already stopped" : "Ends \(Dates().short($0))" } ?? "Not from Sideport")
                    .font(.system(size: 13)).foregroundStyle(Look.quiet)
            }
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? Look.ink : Look.edge, lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            if step != nil {
                Spacer()
                Button("Done") { step = nil }.buttonStyle(BigButton(kind: .ink, height: 48, minWidth: 130)).keyboardShortcut(.defaultAction)
            } else {
                Text(footnote).font(.system(size: 14)).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 210, alignment: .leading)
                Spacer(minLength: 0)
                Button("Cancel") { dismiss() }.buttonStyle(TextButton()).keyboardShortcut(.cancelAction).padding(.trailing, 8)
                if waitUntil != nil {
                    Button("Try it now") { install() }.buttonStyle(TextButton()).padding(.trailing, 8).disabled(phone == nil)
                        .help("Works if Apple still has an App ID for it from this week")
                } else if !needsSignIn {
                    Button("Save as a file") { store.exportWithPanel(draft.app) { dismiss() } }.buttonStyle(TextButton()).padding(.trailing, 8)
                }
                if onPhone { Button("Save") { save() }.buttonStyle(BigButton(kind: .outline, height: 48)) }
                main
            }
        }
    }

    @ViewBuilder private var main: some View {
        if needsSignIn {
            Button("Sign in") { signingIn = true }.buttonStyle(BigButton(kind: .hot, height: 48)).keyboardShortcut(.defaultAction)
        } else if let waitUntil {
            Button("Install it on \(Dates().long(waitUntil))") {
                store.installLater(draft.app, on: waitUntil)
                dismiss()
            }
            .buttonStyle(BigButton(kind: .ink, height: 48)).keyboardShortcut(.defaultAction)
        } else {
            Button(onPhone ? "Save and refresh" : needsRoom ? "Swap and install" : "Install") { install() }
                .buttonStyle(BigButton(kind: .ink, height: 48))
                .keyboardShortcut(.defaultAction)
                .disabled(phone == nil)
        }
    }

    private var footnote: String {
        if needsSignIn { return "Sideport signs apps with your Apple ID." }
        if phone == nil { return "Plug in your iPhone to put it on." }
        if let quota { return Limits.cost(cost, quota) }
        return ""
    }

    private func save() {
        store.update(draft.app)
        store.showToast("Saved. It goes on with the next refresh.")
        dismiss()
    }

    private func install() {
        if needsRoom, let chosen, let udid = phone?.udid {
            store.update(draft.app)
            store.takeOff(name: chosen.name, bundleId: chosen.bundleId, from: udid, replacement: draft.app)
        } else {
            store.install(draft.app)
        }
        dismiss()
    }

    // MARK: Detail pages

    @ViewBuilder private func detail(_ step: Step) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button("Back to \(name)") { self.step = nil }.buttonStyle(TextButton(color: Look.quiet)).lineLimit(1)
            Text(step.rawValue).headline(36)
        }
        switch step {
        case .look: lookPage
        case .runs: runsPage
        case .tweaks: tweaksPage
        case .extras: extrasPage
        case .signing: signingPage
        }
    }

    @ViewBuilder private var lookPage: some View {
        HStack(spacing: 20) {
            AppIcon(path: draft.app.shownIcon, size: 96, name: name)
                .overlay { if iconDrop { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Look.hot, lineWidth: 3) } }
                .onDrop(of: [.fileURL], isTargeted: $iconDrop) { providers in
                    _ = providers.first?.loadObject(ofClass: URL.self) { url, _ in
                        guard let url, NSImage(contentsOf: url) != nil else { return }
                        Task { @MainActor in draft.app.options.iconPath = url.path }
                    }
                    return true
                }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    Button("Choose a picture") {
                        if let url = pickFiles(types: ["png", "jpg", "jpeg", "heic", "icns", "tiff"]).first { o.iconPath.wrappedValue = url.path }
                    }
                    .buttonStyle(BigButton(kind: .outline, height: 36))
                    if !draft.app.options.iconPath.isEmpty {
                        Button("Use its own icon") { o.iconPath.wrappedValue = "" }.buttonStyle(TextButton())
                    }
                }
                Text("Or drop one on the icon.").font(.system(size: 13)).foregroundStyle(Look.quiet)
            }
        }
        field("Name on the home screen", text: o.name, placeholder: draft.info.name)
        toggle(draft.info.fileSharing ? .constant(true) : o.fileSharing, "Show it in the Files app",
               draft.info.fileSharing ? "It already does." : "So you can reach its documents, like saves and mods.")
            .disabled(draft.info.fileSharing)
        toggle(app.autoRefresh, "Refresh it automatically", "When your iPhone's around and it has under \(Int(store.refreshWhenDaysLeft)) days left.")
        Rule()
        field("Version", text: o.version, placeholder: draft.info.version)
        field("Bundle ID", text: o.bundleId,
              placeholder: draft.app.installedBundleId ?? (draft.app.options.autoBundleId ? "\(draft.info.bundleId).<team>" : draft.info.bundleId),
              note: draft.app.installedBundleId.map { "Leave it empty to keep \($0), so refreshing keeps the app's data." }
                ?? (draft.app.options.autoBundleId ? "Leave it empty for the usual ID with your team added. Change it to install a second copy."
                    : "Leave it empty to keep the app's own ID. Change it to install a second copy."))
        toggle(o.autoBundleId, "Automatic bundle ID", draft.app.options.autoBundleId
            ? "Adds your team ID to the app's ID, so it never clashes with the App Store copy."
            : "Keeps \(draft.info.bundleId) as it is. A free Apple ID can't use an ID that's already registered, like the App Store app's own.")
            .disabled(!draft.app.options.bundleId.isEmpty || draft.app.installedBundleId != nil)
        Rule()
        facts
    }

    /// What's in the IPA, for checking it's the right one.
    private var facts: some View {
        let info = draft.info
        let rows = [("Original name", info.name), ("Original ID", info.bundleId),
                    ("Version", info.build.isEmpty ? info.version : "\(info.version) (\(info.build))"),
                    ("Size", byteSize(info.size)), ("Needs", info.minOS.isEmpty ? "" : "iOS \(info.minOS)")].filter { !$0.1.isEmpty }
        return Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
            ForEach(rows, id: \.0) { row in
                GridRow {
                    Text(row.0).foregroundStyle(Look.quiet)
                    Text(row.1).foregroundStyle(Look.ink).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                }
            }
        }
        .font(.system(size: 13))
    }

    @ViewBuilder private var runsPage: some View {
        toggle(o.proMotion, "120 Hz", "Unlocks the high refresh rate on ProMotion iPhones.")
        toggle(o.gameMode, "Game Mode", "Tells iOS to give the app priority.")
        toggle(o.removeDeviceLimits, "Run on any device", "For apps limited to iPads or newer iPhones." + (draft.info.deviceLimited ? " This one is, so it's worth turning on." : ""))
        toggle(o.lowerMinOS, "Allow older iOS", "Sets the minimum to iOS 7.0.")
        field("Exact minimum iOS", text: o.minOS, placeholder: draft.info.minOS)
        toggle(o.iPadFullscreen, "Full screen on iPad", "Turns off Split View and Slide Over for it.")
        toggle(o.liquidGlass, "Liquid Glass", "Marks it as built for iOS 26's design.")
        toggle(o.removeURLSchemes, "Don't open from links", "Avoids clashes with the App Store copy.")
    }

    @ViewBuilder private var tweaksPage: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Tweaks", subtitle: ".deb, .dylib, .framework or .bundle files added to the app.")
            ForEach(draft.app.options.tweaks, id: \.self) { t in
                fileRow((t as NSString).lastPathComponent) { o.tweaks.wrappedValue.removeAll { $0 == t } }
            }
            Button("Add tweaks") {
                o.tweaks.wrappedValue += pickFiles(types: ["deb", "dylib", "framework", "bundle"], multiple: true).map(\.path)
            }
            .buttonStyle(BigButton(kind: .outline, height: 36))
        }
        Picker("Tweak loader", selection: o.tweakLoader) {
            ForEach(TweakLoader.allCases) { Text($0.label).tag($0) }
        }
        .frame(maxWidth: 420)
        switch draft.app.options.tweakLoader {
        case .elleKit:
            toggle(o.elleKit, "Add ElleKit even without tweaks", "With tweaks, it goes in by itself.")
        case .substrate:
            HStack(spacing: 14) {
                Button("Choose CydiaSubstrate.framework") {
                    if let url = pickFiles(types: [], directories: true, message: "Choose your CydiaSubstrate.framework").first {
                        o.substratePath.wrappedValue = url.path
                    }
                }
                .buttonStyle(BigButton(kind: .outline, height: 36))
                let chosen = draft.app.options.substratePath
                Text(chosen.isEmpty ? "None chosen yet" : (chosen as NSString).lastPathComponent)
                    .font(.system(size: 13)).foregroundStyle(chosen.isEmpty ? Look.hotInk : Look.quiet)
            }
            Text("Sideport doesn't include Cydia Substrate, so use your own copy, from a jailbreak's Library/Frameworks for example. It goes in as Frameworks/CydiaSubstrate.framework.")
                .font(.system(size: 13)).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true)
            toggle(o.elleKit, "Add it even without tweaks", "With tweaks, it goes in by itself.")
        case .none:
            Text("Tweaks go in as they are, for ones that bring their own hooking library.").font(.system(size: 13)).foregroundStyle(Look.quiet)
        }
        Rule()
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Replace files inside the app", subtitle: "To swap a config or a picture, say. The path starts inside the .app.")
            ForEach(draft.app.options.replaceFiles.keys.sorted(), id: \.self) { key in
                fileRow("\(key), from \(((draft.app.options.replaceFiles[key] ?? "") as NSString).lastPathComponent)") {
                    o.replaceFiles.wrappedValue.removeValue(forKey: key)
                }
            }
            ReplaceFileRow { path, file in o.replaceFiles.wrappedValue[path] = file }
        }
    }

    @ViewBuilder private var extrasPage: some View {
        let info = draft.info
        Text(quota.map { "Each one that stays in needs its own App ID. \(name) \(Limits.cost(cost, $0).loweredFirst)" } ?? "Extras are the smaller apps that come inside this one.")
            .font(.system(size: 15)).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true)
        toggle(o.removeExtensions, "Leave out extensions",
               info.extensions.isEmpty ? "This app has none." : "Widgets, share buttons and so on: \(info.extensions.joined(separator: ", ")).")
            .disabled(info.extensions.isEmpty)
        toggle(o.removeWatch, "Leave out the Apple Watch app", info.hasWatch ? "Saves an App ID." : "This app has none.")
            .disabled(!info.hasWatch)
    }

    @ViewBuilder private var signingPage: some View {
        Picker("Sign with", selection: app.signing) {
            ForEach(Signing.allCases) { Text($0.label).tag($0) }
        }
        .frame(maxWidth: 420)
        switch draft.app.signing {
        case .appleID:
            if store.accounts.isEmpty {
                Button("Sign in") { signingIn = true }.buttonStyle(BigButton(kind: .hot, height: 40))
            } else {
                Picker("Apple ID", selection: Binding(get: { draft.app.account ?? store.currentAccount?.email ?? "" }, set: { draft.app.account = $0 })) {
                    ForEach(store.accounts) { Text($0.email).tag($0.email) }
                    if let account = draft.app.account, !store.accounts.contains(where: { $0.email == account }) {
                        Text("\(account) (signed out)").tag(account)
                    }
                }
                .frame(maxWidth: 420)
            }
            quietText("A free Apple ID signs apps for 7 days, a paid developer account for a year.")
            Rule()
            SectionTitle(title: "Debugging and JIT are on", subtitle: "Signing with an Apple ID always allows them, which emulators like Dolphin, UTM and PPSSPP need.")
        case .certificate:
            HStack(spacing: 14) {
                Button("Choose the certificate") { app.certFiles.wrappedValue = pickFiles(types: ["p12", "pem"], multiple: true).map(\.path) }
                    .buttonStyle(BigButton(kind: .outline, height: 36))
                quietText(draft.app.certFiles.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))
            }
            HStack(spacing: 14) {
                Button("Choose the provisioning profile") { app.profilePath.wrappedValue = pickFiles(types: ["mobileprovision"]).first?.path }
                    .buttonStyle(BigButton(kind: .outline, height: 36))
                quietText((draft.app.profilePath as NSString?)?.lastPathComponent ?? "")
            }
            Rule()
            SectionTitle(title: "Debugging and JIT", subtitle: "These come from your profile: development ones allow them, distribution and ad-hoc ones don't.")
        case .adhoc:
            quietText("Signs without a certificate, so it only works on jailbroken phones or with TrollStore.")
            toggle(o.enableDebugging, "Allow debugging and JIT", "So debuggers can attach and emulators run at full speed.")
        }
        Rule()
        Picker("Install on", selection: Binding(get: { draft.app.deviceUDID ?? store.selectedDevice?.udid ?? "" }, set: { u in
            draft.app.deviceUDID = u
            draft.app.deviceName = store.devices.first { $0.udid == u }?.name
        })) {
            ForEach(store.devices) { Text($0.where).tag($0.udid) }
            if let u = draft.app.deviceUDID, !store.devices.contains(where: { $0.udid == u }) {
                Text("\(draft.app.deviceName ?? "Your phone"), not connected").tag(u)
            }
            if store.devices.isEmpty && draft.app.deviceUDID == nil { Text("No iPhone connected").tag("") }
        }
        .frame(maxWidth: 420)
    }

    // MARK: Pieces

    private func quietText(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true)
    }

    private func field(_ title: String, text: Binding<String>, placeholder: String, note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: title)
            TextField(placeholder, text: text).textFieldStyle(.roundedBorder).controlSize(.large).accessibilityLabel(title)
            if let note { quietText(note) }
        }
    }

    private func toggle(_ value: Binding<Bool>, _ title: String, _ subtitle: String) -> some View {
        Toggle(isOn: value) {
            SectionTitle(title: title, subtitle: subtitle).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .tint(Look.hot)
    }

    private func fileRow(_ text: String, remove: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Rule()
            HStack {
                Text(text).font(.system(size: 14)).foregroundStyle(Look.ink).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Remove", action: remove).buttonStyle(TextButton()).accessibilityLabel("Remove \(text)")
            }
            .frame(minHeight: 38)
        }
    }
}

struct ReplaceFileRow: View {
    var add: (String, String) -> Void
    @State private var path = ""

    var body: some View {
        HStack(spacing: 10) {
            TextField("Path inside the app, like Data/config.json", text: $path).textFieldStyle(.roundedBorder).controlSize(.large)
            Button("Choose the file") {
                if let url = pickFiles(types: []).first {
                    add(path, url.path)
                    path = ""
                }
            }
            .buttonStyle(BigButton(kind: .outline, height: 36))
            .disabled(path.isEmpty)
        }
    }
}
