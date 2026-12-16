import SwiftUI

#if !CHINA_BUILD
struct EmbeddedTailnetSection: View {
    let enabled: Bool
    @State private var removing: EmbeddedTailnetNode?
    private let networks = EmbeddedTailnets.shared

    var body: some View {
        Section {
            ForEach(networks.nodes, id: \.profile.id) { node in
                VStack(alignment: .leading, spacing: 5) {
                    Text(node.profile.name)
                    if let tailnet = node.status?.tailnet { Text(tailnet).font(.caption) }
                    Text(node.error ?? node.status?.state ?? String(localized: "Disconnected"))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        if enabled, node.status?.isRunning != true {
                            Button(node.started ? "Sign in" : "Connect") {
                                Task { await node.signIn() }
                            }
                        }
                        Spacer()
                        Button("Remove", role: .destructive) { removing = node }
                    }
                    .buttonStyle(.borderless)
                }
                .themedRow()
            }
            NavigationLink {
                AddEmbeddedTailnetView()
            } label: {
                Label("Add tailnet", systemImage: "plus")
            }
            .disabled(!enabled)
            .themedRow()
        } header: {
            Text("Additional tailnets")
        } footer: {
            if enabled {
                Text("Choose an embedded tailnet in each host's settings. Automatic routing uses the primary tailnet.")
            } else {
                Text("Connect rootshell Only to add a tailnet.")
            }
        }
        .confirmationDialog(
            "Remove this tailnet?",
            isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), presenting: removing
        ) { node in
            Button("Remove", role: .destructive) { Task { await networks.remove(node) } }
        } message: { node in
            Text("Hosts assigned to \(node.profile.name) will stop connecting until you choose another route.")
        }
    }
}

private struct AddEmbeddedTailnetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var settings = VPNTailnetSettings()
    @State private var authKey = ""

    private var label: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var duplicate: Bool {
        EmbeddedTailnets.shared.nodes.contains {
            $0.profile.name.localizedCaseInsensitiveCompare(label) == .orderedSame
        }
            || label.localizedCaseInsensitiveCompare(String(localized: "Primary")) == .orderedSame
            || label.localizedCaseInsensitiveCompare(String(localized: "Automatic")) == .orderedSame
            || label.localizedCaseInsensitiveCompare(String(localized: "Unavailable")) == .orderedSame
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name).themedRow()
                Toggle("Accept subnet routes", isOn: $settings.acceptRoutes).themedRow()
            } footer: {
                if duplicate { Text("Choose a different name.") }
            }
            Section {
                TextField("Headscale server", text: $settings.controlURL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .themedRow()
                SecureField("Pre-auth key", text: $authKey).themedRow()
            } header: {
                Text("Optional")
            } footer: {
                if settings.normalizedControlURL == nil { Text("Enter an HTTPS URL.") }
            }
        }
        .themedList()
        .navigationTitle("Add tailnet")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    guard let url = settings.normalizedControlURL else { return }
                    let profile = EmbeddedTailnet(
                        id: UUID(), name: label, controlURL: url, acceptRoutes: settings.acceptRoutes)
                    let node = EmbeddedTailnets.shared.add(profile)
                    let key = authKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    dismiss()
                    Task { await node.signIn(authKey: key) }
                }
                .disabled(label.isEmpty || duplicate || settings.normalizedControlURL == nil)
            }
        }
    }
}
#endif
