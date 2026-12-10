import SwiftUI
import HomeHubCore

/// Everything about the app row in one place: your apps (drag to reorder, remove) and the apps to add.
/// A row in the lists does nothing when tapped; only its buttons change anything.
struct AppShortcutsScreen: View {
    @EnvironmentObject private var vm: RemoteViewModel
    @Environment(\.term) private var term
    @State private var custom = false

    var body: some View {
        // Inside Settings, which draws the header and scrolls (Home Hub).
        content.sheet(isPresented: $custom) { CustomAppSheet().themed(term).environmentObject(vm) }
    }

    @ViewBuilder private var content: some View {
        let apps = vm.apps
        VStack(alignment: .leading, spacing: 0) {
                SettingsSection(title: "Your apps (\(apps.count))")
                if apps.isEmpty {
                    Text("None yet. Add some below.").font(term.font(13)).foregroundColor(term.dim)
                } else {
                    Text("Drag the handle to reorder.").font(term.font(12)).foregroundColor(term.dim).padding(.bottom, 4)
                    ReorderableList(items: vm.apps, keyOf: \.link, nameOf: \.name, onMove: { vm.moveApp(from: $0, to: $0 + $1) }) { app in
                        AppTile(name: app.name, size: 40)
                        Text(app.name).font(term.font(16, bold: true)).foregroundColor(term.text).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        TButton(kind: .text, action: { vm.removeApp(at: vm.apps.firstIndex(of: app) ?? 0) }) { Text("Remove") }
                            .accessibilityIdentifier("remove-" + app.name)
                    }
                }

                // Apps already in your list are not offered again: they are above, with their Remove button.
                // Whatever is open on the TV right now is offered too, even when it is not in the catalog.
                if vm.tvState.on != false, let pkg = vm.tvState.appPackage {
                    let open = shortcutForPackage(pkg, label: vm.tvState.appLabel)
                    if !apps.contains(where: { $0.link == open.link }) {
                        SettingsSection(title: "Open on your TV now")
                        CatalogRow(app: open, subtitle: "Currently open") { vm.addApp(open) }
                    }
                }

                SettingsSection(title: "Add apps")
                let available = appCatalog.filter { entry in !apps.contains { $0.link == entry.link } }
                if available.isEmpty { Text("All apps are in your list.").font(term.font(13)).foregroundColor(term.dim) }
                ForEach(available, id: \.link) { app in
                    CatalogRow(app: app, subtitle: nil) { vm.addApp(app) }
                }

                SettingsSection(title: "Something else")
                TButton(kind: .outlined, action: { custom = true }) { Text("Add by link or package…").frame(maxWidth: .infinity) }
                TButton(kind: .text, action: vm.resetApps) { Text("Reset to defaults").frame(maxWidth: .infinity) }
        }
    }
}

private struct CatalogRow: View {
    @Environment(\.term) private var term
    let app: AppShortcut
    let subtitle: String?
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            AppTile(name: app.name, size: 44)
            VStack(alignment: .leading, spacing: 0) {
                Text(app.name).font(term.font(16, bold: true)).foregroundColor(term.text).lineLimit(1)
                if let subtitle { Text(subtitle).font(term.font(12)).foregroundColor(term.dim) }
            }
            Spacer(minLength: 0)
            TButton(kind: .outlined, action: onAdd) { Text("Add") }
                .accessibilityIdentifier("add-" + app.name)
        }
        .padding(.vertical, 4)
    }
}

/// The rows of your apps. Drag a row by its handle: it follows the finger and the list reorders under it.
private struct CustomAppSheet: View {
    @EnvironmentObject private var vm: RemoteViewModel
    @Environment(\.term) private var term
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var link = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add by link or package").font(term.font(22, bold: true)).foregroundColor(term.text)
            Text("A web link, or a package name like com.netflix.ninja (opens its Play Store page: press OK on Open).")
                .font(term.font(13)).foregroundColor(term.dim)
            TField(label: "Name", text: $name)
            TField(label: "Package name or link", text: $link, keyboard: .URL)
            Spacer(minLength: 0)
            HStack {
                TButton(kind: .text, action: { dismiss() }) { Text("Cancel") }
                Spacer()
                TButton(action: {
                    vm.addApp(AppShortcut(name: name.trimmingCharacters(in: .whitespaces), link: customLink(link)))
                    dismiss()
                }) { Text("Add") }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || link.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(term.bg.ignoresSafeArea())
        .environment(\.term, term)
        .presentationDetents([.medium])
    }
}
