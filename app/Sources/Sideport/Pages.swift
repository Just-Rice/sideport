import SwiftUI

/// A page other than the week: a headline, then its sections.
struct PageBody<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text(title).headline(48)
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Look.margin)
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
    }
}

// MARK: - Phones

struct PhonesView: View {
    @EnvironmentObject var store: Store
    @State private var enablingWifi: String?

    var body: some View {
        PageBody(title: title) {
            if store.devices.isEmpty {
                Text("Plug your iPhone in with a cable and tap Trust on it. Then turn on Wi-Fi here, and from then on it works without the cable whenever you're both on the same network.")
                    .font(.system(size: 16)).foregroundStyle(Look.quiet).frame(maxWidth: 560, alignment: .leading)
            }
            ForEach(store.devices) { d in phone(d) }
        }
        .task(id: store.devices.map(\.udid)) {
            for d in store.devices where store.deviceApps[d.udid] == nil { await store.loadDeviceApps(d.udid) }
        }
    }

    private var title: String {
        switch store.devices.count {
        case 0: return "No iPhone connected."
        case 1: return "\(store.devices[0].name) is here."
        default: return "\(Week.word(store.devices.count).capitalizedFirst) phones are here."
        }
    }

    private func phone(_ d: DeviceInfo) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Rule(strong: true)
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(d.name).font(.system(size: 20, weight: .semibold)).foregroundStyle(Look.ink)
                Text("\(d.model), iOS \(d.ios), on \(d.connectionLabel)").font(.system(size: 14)).foregroundStyle(Look.quiet)
                Spacer()
                Button("Copy its ID") {
                    copyToClipboard(d.udid)
                    store.showToast("Copied.")
                }
                .buttonStyle(TextButton())
                .help(d.udid)
            }
            wifi(d)
            if let apps = store.deviceApps[d.udid] { list(apps, d) } else {
                Text("Reading what's on it").font(.system(size: 14)).foregroundStyle(Look.quiet)
            }
        }
    }

    /// Whether the phone works without the cable, and the button that makes it.
    private func wifi(_ d: DeviceInfo) -> some View {
        HStack(spacing: 14) {
            Group {
                switch (d.connection, d.wifiEnabled) {
                case ("usb", .some(true)):
                    Text(d.paired ? "Wi-Fi is on. You can unplug it, and Sideport finds it on the same network." : "Wi-Fi is on.")
                case ("usb", _):
                    Text("Turn on Wi-Fi to install and refresh without the cable.")
                case ("network", _):
                    Text("macOS can't see this phone right now, so Sideport is reaching it directly over Wi-Fi.")
                default:
                    Text("Connected over Wi-Fi.")
                }
            }
            .font(.system(size: 14)).foregroundStyle(Look.quiet)
            Spacer()
            if d.connection == "usb" && d.wifiEnabled != true {
                Button(enablingWifi == d.udid ? "Turning on" : "Turn on Wi-Fi") {
                    Task {
                        enablingWifi = d.udid
                        await store.enableWifi(d.udid)
                        enablingWifi = nil
                    }
                }
                .buttonStyle(BigButton(kind: .ink, height: 36))
                .disabled(enablingWifi != nil)
            }
            if d.paired {
                Button("Forget pairing") { Task { await store.forgetPairing(d.udid) } }
                    .buttonStyle(TextButton())
                    .help("Sideport stops reaching this phone directly over Wi-Fi. Plug it in and turn on Wi-Fi to undo it.")
            }
        }
    }

    private func list(_ apps: [DeviceApp], _ d: DeviceInfo) -> some View {
        let sorted = apps.sorted { a, b in
            a.sideloaded != b.sideloaded ? a.sideloaded : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
        return VStack(spacing: 0) {
            ForEach(sorted) { a in
                Rule()
                HStack(spacing: 14) {
                    Text(a.name).font(.system(size: 16)).foregroundStyle(Look.ink)
                    Text(store.library.contains { $0.installedBundleId == a.bundleId } ? "\(a.version), signed by Sideport" : a.sideloaded ? "\(a.version), sideloaded" : a.version)
                        .font(.system(size: 13)).foregroundStyle(Look.quiet)
                    Spacer()
                    Text(a.bundleId).font(.system(size: 12, design: .monospaced)).foregroundStyle(Look.quiet).truncationMode(.middle).textSelection(.enabled)
                    Button("Take off") { store.takeOff(name: a.name, bundleId: a.bundleId, from: d.udid) }
                        .buttonStyle(TextButton())
                        .disabled(store.leaving.contains { $0.bundleId == a.bundleId && $0.udid == d.udid })
                        .accessibilityLabel("Take \(a.name) off the phone")
                }
                .lineLimit(1)
                .frame(minHeight: 44)
            }
        }
    }
}

// MARK: - Apple ID

struct AccountView: View {
    @EnvironmentObject var store: Store
    @Binding var signingIn: Bool
    @State private var shown: String?
    @State private var appIds: [[String: Any]] = []
    @State private var certs: [[String: Any]] = []
    @State private var loading = false
    @State private var error: String?
    @State private var revoking: String?

    var body: some View {
        PageBody(title: store.accounts.isEmpty ? "Sign in and you're set." : "Signed in.") {
            if store.accounts.isEmpty {
                Text("Sideport uses your Apple ID to sign apps, the way Xcode does. Your password only goes to Apple, and Sideport keeps the login on this Mac.")
                    .font(.system(size: 16)).foregroundStyle(Look.quiet).frame(maxWidth: 560, alignment: .leading)
                Button("Sign in") { signingIn = true }.buttonStyle(BigButton(kind: .hot, height: 48))
            } else {
                VStack(spacing: 0) {
                    ForEach(store.accounts) { a in
                        Rule()
                        HStack(spacing: 14) {
                            Text(a.email).font(.system(size: 16)).foregroundStyle(Look.ink)
                            Text([a.firstName, a.team.isEmpty ? "" : "team \(a.team)", a.selected && store.accounts.count > 1 ? "used for new apps" : ""]
                                .filter { !$0.isEmpty }.joined(separator: ", ")).font(.system(size: 13)).foregroundStyle(Look.quiet)
                            Spacer()
                            Button("App IDs and certificates") { Task { await load(a.email) } }.buttonStyle(TextButton())
                            Button("Sign out") { Task { await store.logout(a.email) } }.buttonStyle(TextButton())
                        }
                        .lineLimit(1)
                        .frame(minHeight: 48)
                    }
                    Rule()
                }
                Button("Add another Apple ID") { signingIn = true }.buttonStyle(BigButton(kind: .outline, height: 40))
                if let quota = store.appIdQuota {
                    Text("\(Limits.appIds(quota)). A free Apple ID signs apps for 7 days and can have \(Store.freeAppLimit) on a phone at once.")
                        .font(.system(size: 14)).foregroundStyle(Look.quiet)
                }
            }
            if loading { Text("Asking Apple").font(.system(size: 14)).foregroundStyle(Look.quiet) }
            if let error {
                Text(error).font(.system(size: 14)).foregroundStyle(Look.hotInk).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if !appIds.isEmpty { appIdList }
            if !certs.isEmpty { certList }
        }
        .confirmationDialog("Revoke this certificate?", isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
                            presenting: revoking) { serial in
            Button("Revoke", role: .destructive) { change("revoke_certificate", ["serial": serial]) }
            Button("Keep it", role: .cancel) {}
        } message: { _ in
            Text("Every app signed with it stops opening until you refresh it. This can't be undone.")
        }
    }

    private var appIdList: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(title: "App IDs", subtitle: "Deleting one doesn't give it back any sooner.").padding(.bottom, 10)
            ForEach(appIds.indices, id: \.self) { i in
                let identifier = appIds[i]["identifier"] as? String ?? ""
                let used = store.library.first { $0.installedBundleId == identifier }
                Rule()
                HStack(spacing: 14) {
                    Text(identifier).font(.system(size: 13, design: .monospaced)).foregroundStyle(Look.ink).textSelection(.enabled)
                    if let used { Text("used by \(used.displayName)").font(.system(size: 13)).foregroundStyle(Look.quiet) }
                    Spacer()
                    if used == nil {
                        Button("Delete") { change("delete_app_id", ["app_id": appIds[i]["id"] as? String ?? ""]) }
                            .buttonStyle(TextButton()).accessibilityLabel("Delete \(identifier)")
                    }
                }
                .lineLimit(1)
                .frame(minHeight: 40)
            }
        }
    }

    private var certList: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(title: "Signing certificates", subtitle: "Every app signed with one stops opening if you revoke it.").padding(.bottom, 10)
            ForEach(certs.indices, id: \.self) { i in
                let c = certs[i], serial = c["serial"] as? String ?? ""
                Rule()
                HStack(spacing: 14) {
                    Text(c["machine"] as? String ?? c["name"] as? String ?? "Certificate").font(.system(size: 16)).foregroundStyle(Look.ink)
                    Text("\(c["status"] as? String ?? ""), \(serial)").font(.system(size: 13)).foregroundStyle(Look.quiet).truncationMode(.middle)
                    Spacer()
                    Button("Revoke\u{2026}") { revoking = serial }.buttonStyle(TextButton(color: Look.hotInk))
                }
                .lineLimit(1)
                .frame(minHeight: 44)
            }
        }
    }

    /// Runs a change on the account being shown, says so if Apple refused it, and reads the lists again.
    private func change(_ command: String, _ args: [String: Any]) {
        guard let email = shown else { return }
        Task {
            var args = args
            args["email"] = email
            var problem: String?
            do {
                try await store.engine.call(command, args)
                store.showToast(command == "revoke_certificate" ? "Revoked. Refresh your apps to sign them again." : "Deleted.")
            } catch {
                problem = "Apple said no: \(error.localizedDescription)"
            }
            await load(email)
            if let problem { error = problem }
        }
    }

    private func load(_ email: String) async {
        if shown != email {
            appIds = []
            certs = []
        }
        shown = email
        loading = true
        error = nil
        defer { loading = false }
        do {
            appIds = try await store.engine.call("app_ids", ["email": email]) as? [[String: Any]] ?? []
            certs = try await store.engine.call("certificates", ["email": email]) as? [[String: Any]] ?? []
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct LoginSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Group {
            if let p = store.prompt, p.kind == "two_factor" { TwoFactorView(prompt: p) } else { form }
        }
        .padding(36)
        .frame(width: 480)
        .frame(minHeight: 340)
        .background(Look.paper)
        .onAppear { store.signingIn = true }
        .onDisappear { store.signingIn = false }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Sign in with your Apple ID").headline(28)
            Text("Your password only goes to Apple.").font(.system(size: 14)).foregroundStyle(Look.quiet)
            TextField("Email", text: $email).textFieldStyle(.roundedBorder).textContentType(.username).controlSize(.large)
            SecureField("Password", text: $password).textFieldStyle(.roundedBorder).textContentType(.password).controlSize(.large)
            if let error {
                Text(error).font(.system(size: 13)).foregroundStyle(Look.hotInk).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Button(busy ? "Talking to Apple" : "Sign in") {
                    busy = true
                    error = nil
                    Task {
                        do {
                            try await store.login(email: email, password: password)
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                        busy = false
                    }
                }
                .buttonStyle(BigButton(kind: .hot, height: 44))
                .keyboardShortcut(.defaultAction)
                .disabled(email.isEmpty || password.isEmpty || busy)
                Button("Cancel") { dismiss() }.buttonStyle(BigButton(kind: .outline, height: 44)).keyboardShortcut(.cancelAction)
            }
        }
    }
}

/// The verification code step, shown inside the sign-in sheet (or on its own if Apple asks again later).
struct TwoFactorView: View {
    @EnvironmentObject var store: Store
    var prompt: Prompt
    @State private var code = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Six digits from Apple").headline(28)
            Text(prompt.method == "sms" ? "They're in a text message." : "They're on your other Apple devices now.")
                .font(.system(size: 14)).foregroundStyle(Look.quiet)
            TextField("", text: $code, prompt: Text("000000"))
                .font(.system(size: 40, weight: .bold)).monospacedDigit()
                .textFieldStyle(.plain)
                .padding(.vertical, 8)
                .overlay(alignment: .bottom) { Rectangle().fill(focused ? Look.hot : Look.edge).frame(height: 2) }
                .accessibilityLabel("Verification code")
                .focused($focused)
                .onAppear { focused = true }
                .onChange(of: code) { v in
                    let digits = String(v.filter(\.isNumber).prefix(6))
                    if digits != v { code = digits }
                    if digits.count == 6 { store.answerPrompt(["code": digits]) }
                }
            if !prompt.phones.isEmpty {
                Menu("Text me a code instead") {
                    ForEach(prompt.phones, id: \.id) { p in Button(p.label) { store.answerPrompt(["sms_phone": p.id]) } }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            Spacer(minLength: 0)
            Button("Cancel") { store.answerPrompt(["cancel": true]) }
                .buttonStyle(BigButton(kind: .outline, height: 44)).keyboardShortcut(.cancelAction)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Questions from the engine outside sign-in: a later code request, or revoking a certificate.
struct PromptSheet: View {
    @EnvironmentObject var store: Store
    var prompt: Prompt

    var body: some View {
        Group {
            if prompt.kind == "two_factor" {
                TwoFactorView(prompt: prompt)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Apple needs a certificate back").headline(28)
                    Text(prompt.message).font(.system(size: 15)).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    HStack(spacing: 10) {
                        Button("Revoke and carry on") { store.answerPrompt(["confirm": true]) }.buttonStyle(BigButton(kind: .hot, height: 44))
                        Button("Cancel") { store.answerPrompt(["confirm": false]) }
                            .buttonStyle(BigButton(kind: .outline, height: 44)).keyboardShortcut(.cancelAction)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(36)
        .frame(width: 480)
        .frame(minHeight: 340)
        .background(Look.paper)
        .interactiveDismissDisabled()
    }
}

// MARK: - History

struct HistoryView: View {
    @EnvironmentObject var store: Store
    @State private var showLog = false

    var body: some View {
        PageBody(title: showLog ? "The full log." : store.activity.isEmpty ? "Nothing's happened yet." : "What's happened.") {
            HStack(spacing: 22) {
                Button(showLog ? "Back to history" : "Show the full log") { showLog.toggle() }.buttonStyle(TextButton())
                if showLog {
                    Button("Copy it") {
                        copyToClipboard(store.engineLog.joined(separator: "\n"))
                        store.showToast("Copied.")
                    }
                    .buttonStyle(TextButton())
                }
            }
            if showLog {
                Text(store.engineLog.suffix(600).joined(separator: "\n"))
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(Look.ink).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if store.activity.isEmpty {
                Text("Every install and refresh gets a line here, including the ones Sideport does on its own.")
                    .font(.system(size: 16)).foregroundStyle(Look.quiet)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(store.activity) { entry in
                        Rule()
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title).font(.system(size: 16, weight: entry.ok ? .regular : .semibold))
                                    .foregroundStyle(entry.ok ? Look.ink : Look.hotInk)
                                Text(entry.detail).font(.system(size: 13)).foregroundStyle(Look.quiet).textSelection(.enabled).lineLimit(3)
                            }
                            Spacer()
                            Text("\(Dates().spoken(entry.date).capitalizedFirst), \(Dates().time(entry.date))").font(.system(size: 13)).foregroundStyle(Look.quiet)
                        }
                        .padding(.vertical, 12)
                    }
                }
            }
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section("Refreshing") {
                Toggle("Refresh apps on their own when your iPhone is around", isOn: $store.autoRefresh)
                Stepper("Start when an app has \(Int(store.refreshWhenDaysLeft)) day\(store.refreshWhenDaysLeft == 1 ? "" : "s") left", value: $store.refreshWhenDaysLeft, in: 1...6)
                Toggle("Tell me the day before an app stops opening", isOn: $store.notify)
            }
            Section("On this Mac") {
                Toggle("Open Sideport when I log in", isOn: $store.openAtLogin)
                note("It sits in the menu bar, so it can refresh apps on its own.")
                HStack {
                    Text("Folder for your IPAs")
                    Spacer()
                    Text((store.watchFolder as NSString).abbreviatingWithTildeInPath).foregroundStyle(.secondary)
                    Button("Change\u{2026}") {
                        if let url = pickFiles(types: [], directories: true).first { store.watchFolder = url.path }
                    }
                }
                note("Every IPA in it shows up in Sideport, and Sideport tells you when one is newer than what's on your phone.")
            }
            Section("Sideloadly") {
                Picker("Sign with", selection: $store.certificateMode) {
                    Text("Sideloadly's certificate while it's valid").tag("auto")
                    Text("Sideport's own certificate").tag("own")
                }
                note("Sideloadly's means nothing gets revoked, so apps you installed with it keep opening.")
                Button("Bring Apps Over from Sideloadly") { Task { await store.importSideloadly() } }.disabled(!store.canImportSideloadly)
            }
        }
        .formStyle(.grouped)
        .tint(Look.hot)
        .frame(width: 560, height: 500)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
    }
}
