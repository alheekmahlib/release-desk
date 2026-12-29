import AppKit
import ReleaseKit
import SwiftUI

/// The values of an app on Partner Center's Product identity page, typed or pasted in.
struct UnlinkedAppDraft: Equatable {
    var name = ""
    var storeID = ""
    var identityName = ""
    var publisher = ""
    var publisherDisplayName = ""

    init() {}

    /// Starts from an app already there, or only its publisher for the account's next app.
    init(_ app: UnlinkedStoreApp, publisherOnly: Bool = false) {
        publisher = app.publisher
        publisherDisplayName = app.publisherDisplayName
        guard !publisherOnly else { return }
        name = app.name
        storeID = app.storeID
        identityName = app.identityName
    }

    var app: UnlinkedStoreApp {
        UnlinkedStoreApp(storeID: storeID, name: name, identityName: identityName, publisher: publisher, publisherDisplayName: publisherDisplayName)
    }
    var filled: Bool { ![name, storeID, identityName, publisher, publisherDisplayName].contains { $0.trimmed.isEmpty } }
}

/// The form rows for those values, named as Partner Center names them.
struct UnlinkedAppFields: View {
    @Binding var draft: UnlinkedAppDraft

    var body: some View {
        field("App name", $draft.name, prompt: "As reserved in the Store")
        field("Store ID", $draft.storeID, prompt: "e.g. 9NBLGGH4R315")
        field("Package/Identity/Name", $draft.identityName, prompt: "e.g. 12345Publisher.AppName")
        field("Package/Identity/Publisher", $draft.publisher, prompt: "CN=XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX")
        field("PublisherDisplayName", $draft.publisherDisplayName, prompt: "e.g. Your name")
        if draft.filled, let problem = draft.app.problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
        }
    }

    private func field(_ title: String, _ value: Binding<String>, prompt: String) -> some View {
        LabeledContent(title) {
            TextField(title, text: value, prompt: Text(prompt)).labelsHidden().multilineTextAlignment(.trailing).sensitive(5)
        }
    }
}

/// The apps of a Partner Center account that isn't linked: add, change and remove them by hand.
struct UnlinkedAppsEditor: View {
    let team: Team
    @State private var editing: Editing?

    struct Editing: Identifiable {
        let id = UUID()
        /// The app being changed; nil for a new one.
        var original: UnlinkedStoreApp?
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.raised").foregroundStyle(.secondary)
            Text("This account isn't linked. Release Desk builds the MSIX, and you upload it in Partner Center.")
                .font(.callout).foregroundStyle(.secondary)
            Spacer()
            if let apps = team.unlinkedApps, !apps.isEmpty {
                Menu("Edit app") {
                    ForEach(apps) { a in Button(a.name) { editing = Editing(original: a) } }
                }
                .menuStyle(.button).buttonStyle(.glass).fixedSize()
            }
            Button { editing = Editing() } label: { Label("Add an app", systemImage: "plus") }.buttonStyle(.glass)
        }
        .card(radius: 14, padding: 12)
        .sheet(item: $editing) { UnlinkedAppSheet(team: team, original: $0.original) }
    }
}

private struct UnlinkedAppSheet: View {
    let team: Team
    let original: UnlinkedStoreApp?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft = UnlinkedAppDraft()

    private var others: [UnlinkedStoreApp] { (team.unlinkedApps ?? []).filter { $0.id != original?.id } }
    private var taken: Bool { model.app(draft.app.appID) != nil && draft.app.storeID != original?.storeID }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Text("In Partner Center open the app, then Product management → Product identity, and copy these values.")
                        .font(.caption).foregroundStyle(.secondary)
                    UnlinkedAppFields(draft: $draft)
                    if taken { Label("Release Desk already has this Store ID.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                } header: {
                    Text(original == nil ? "Add an app" : "Edit app")
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            HStack {
                if let original {
                    Button("Remove", role: .destructive) {
                        model.setUnlinkedApps(others, team: team, removed: original)
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    model.setUnlinkedApps(others + [draft.app], team: team, removed: original?.storeID == draft.app.storeID ? nil : original)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent).tint(Palette.indigo)
                .disabled(!draft.filled || draft.app.problem != nil || taken)
            }
            .padding(20)
        }
        .frame(width: 600, height: 440)
        .onAppear {
            if let original { draft = UnlinkedAppDraft(original) }
            else if let first = team.unlinkedApps?.first { draft = UnlinkedAppDraft(first, publisherOnly: true) }
        }
    }
}

/// On the page of an app that isn't linked: how a release goes, and the last MSIX built.
struct UnlinkedAppSection: View {
    let app: UnlinkedStoreApp
    @Environment(AppModel.self) private var model

    /// The newest MSIX in the project's build folder.
    private var latest: URL? {
        guard let link = model.workspace.link(for: app.appID) else { return nil }
        let dir = link.url.appendingPathComponent("build/windows/release-desk")
        let files = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])?.compactMap { $0 as? URL } ?? []
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        return files.filter { $0.pathExtension == "msix" }.max { date($0) < date($1) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Not linked to Partner Center", symbol: "hand.raised")
            Text("Release Desk builds the MSIX on GitHub and saves it on this Mac. You upload it in Partner Center, with What's new. The review status isn't shown here.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let latest {
                HStack {
                    Image(systemName: "shippingbox.fill").foregroundStyle(Palette.cyan)
                    Text(latest.lastPathComponent).font(.callout.monospaced()).sensitive(5)
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([latest]) }.buttonStyle(.glass)
                }
                .card()
            }
        }
    }
}

/// After an MSIX build: what is left to do by hand.
struct UploadByHandActions: View {
    let run: ReleaseRun
    let app: UnlinkedStoreApp

    var body: some View {
        Link(destination: partnerCenterURL(app.storeID)) { Label("Upload in Partner Center", systemImage: "arrow.up.right.square") }
            .buttonStyle(.glassProminent).controlSize(.large)
        if run.plan.whatsNew.count == 1, let text = run.plan.whatsNew.values.first {
            Button { copyToPasteboard(text) } label: { Label("Copy What's new", systemImage: "doc.on.doc") }
                .buttonStyle(.glass).controlSize(.large)
        } else if !run.plan.whatsNew.isEmpty {
            Menu {
                ForEach(run.plan.whatsNew.keys.sorted(), id: \.self) { lang in
                    Button("\(StoreLanguages.name(lang))  ·  \(lang)") { copyToPasteboard(run.plan.whatsNew[lang] ?? "") }
                }
            } label: { Label("Copy What's new", systemImage: "doc.on.doc") }
                .menuStyle(.button).buttonStyle(.glass).controlSize(.large).fixedSize()
        }
    }
}

func partnerCenterURL(_ storeID: String) -> URL {
    URL(string: "https://partner.microsoft.com/dashboard/products/\(storeID)/overview") ?? URL(string: "https://partner.microsoft.com/dashboard")!
}
