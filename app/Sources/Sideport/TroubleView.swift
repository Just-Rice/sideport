import SwiftUI

/// Shown when an app doesn't make it onto the phone: what's safe, what happens next, and a way to try again.
/// It stays up while Sideport retries, so the same screen ends in good news.
struct TroubleView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    var item: Store.TroubleCase
    var signIn: () -> Void

    private var app: LibraryApp? { store.library.first { $0.id == item.appId } }
    private var job: Job? { store.jobs.first { $0.appId == item.appId } }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            if let app {
                let text = words(app)
                VStack(alignment: .leading, spacing: 10) {
                    Text(text.head).headline(36)
                    Text(text.why).font(.system(size: 15)).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true)
                }
                bars(app)
                Rule(strong: true)
                VStack(alignment: .leading, spacing: 8) {
                    Text(text.nextHead).font(.system(size: 16, weight: .semibold)).foregroundStyle(Look.ink)
                    Text(text.next).font(.system(size: 14)).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                buttons(app)
            }
        }
        .padding(EdgeInsets(top: 36, leading: Look.margin, bottom: 30, trailing: Look.margin))
        .frame(width: 680)
        .frame(minHeight: 540)
        .background(Look.paper)
    }

    private func words(_ app: LibraryApp) -> (head: String, why: String, nextHead: String, next: String) {
        let name = app.displayName
        let wifi = store.selectedDevice?.wifi == true
        if job != nil {
            return ("Found your iPhone. Carrying on.", "\(name) is being signed and sent again.",
                    wifi ? "Keep it on the same Wi-Fi" : "Keep it plugged in",
                    app.isInstalled ? "If it drops again, the copy on your phone stays as it is." : "If it drops again, you can pick up from here.")
        }
        if let t = Trouble(app, quota: store.appIdQuota) {
            let swapped = item.swappedOut.map { " \($0) had already come off to make room." } ?? ""
            return (t.headline, t.why + swapped, t.nextHead, t.next)
        }
        let end = app.expires.map { Dates().spoken($0) }
        return ("\(name) made it.", "It's on your phone and signed\(app.expires.map { " until \(Dates().long($0))" } ?? "").",
                end.map { "Nothing for \(name) until \($0)" } ?? "Nothing else to do",
                store.autoRefresh && app.autoRefresh ? "It renews itself if your iPhone is around." : "Refresh it again before then.")
    }

    private func bars(_ app: LibraryApp) -> some View {
        let done = store.library.filter { item.done.contains($0.id) && $0.id != app.id }
        let timeline = Timeline(apps: done + [app])
        return VStack(alignment: .leading, spacing: 18) {
            ForEach(done.prefix(2)) { d in bar(d, note: "Done", hot: false, timeline) }
            if app.expires != nil || job != nil {
                bar(app, note: job?.note(wifi: store.selectedDevice?.wifi == true) ?? Trouble(app)?.note ?? "Done",
                    hot: job != nil || app.lastError != nil, timeline)
            }
        }
    }

    private func bar(_ app: LibraryApp, note: String, hot: Bool, _ timeline: Timeline) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(app.displayName).font(.system(size: 17, weight: .semibold)).foregroundStyle(Look.ink)
                Text(note).font(.system(size: 14)).foregroundStyle(hot ? Look.hotInk : Look.quiet)
            }
            .lineLimit(1)
            DayBar(reach: timeline.reach(app.expires), label: app.expires.map { Dates().short($0) } ?? "Not on the phone yet", hot: hot, height: 46)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func buttons(_ app: LibraryApp) -> some View {
        HStack(spacing: 10) {
            if job != nil {
                Button("Sending \(app.displayName)") {}.buttonStyle(BigButton(kind: .soft, height: 48, minWidth: 150)).disabled(true)
                Button("Close") { dismiss() }.buttonStyle(BigButton(kind: .outline, height: 48)).keyboardShortcut(.cancelAction)
            } else if let t = Trouble(app, quota: store.appIdQuota) {
                main(app, t)
                Button("Leave it for now") { dismiss() }.buttonStyle(BigButton(kind: .outline, height: 48)).keyboardShortcut(.cancelAction)
                Button("Copy details") {
                    copyToClipboard("\(app.displayName) \(app.version) (\(app.originalBundleId))\n\(app.lastError ?? "")")
                    store.showToast("Copied.")
                }
                .buttonStyle(BigButton(kind: .outline, height: 48))
            } else {
                Button("Done") { dismiss() }.buttonStyle(BigButton(kind: .ink, height: 48, minWidth: 150)).keyboardShortcut(.defaultAction)
            }
        }
    }

    @ViewBuilder private func main(_ app: LibraryApp, _ t: Trouble) -> some View {
        switch t.kind {
        case .signIn:
            Button("Sign in") { dismiss(); signIn() }.buttonStyle(BigButton(kind: .hot, height: 48, minWidth: 150))
        case .phoneFull:
            Button("Make room") { dismiss(); store.edit(app) }.buttonStyle(BigButton(kind: .hot, height: 48, minWidth: 150))
        case .missingIPA:
            Button("Find the IPA") {
                if let url = pickFiles(types: ["ipa"], message: "Choose the IPA for \(app.displayName)").first { dismiss(); store.add(url: url) }
            }
            .buttonStyle(BigButton(kind: .hot, height: 48, minWidth: 150))
        case .appIds where store.appIdQuota?.nextFree.map({ $0 > Date() }) == true:
            let date = store.appIdQuota!.nextFree!
            Button("Try on \(Dates().long(date))") { store.installLater(app, on: date); dismiss() }
                .buttonStyle(BigButton(kind: .ink, height: 48, minWidth: 150))
        default:
            Button("Try again") { store.install(app) }
                .buttonStyle(BigButton(kind: .hot, height: 48, minWidth: 150))
                .keyboardShortcut(.defaultAction)
                .disabled(store.selectedDevice == nil)
        }
    }
}
