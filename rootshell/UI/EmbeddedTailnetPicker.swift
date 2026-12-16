import SwiftUI

struct EmbeddedTailnetPicker: View {
    @Binding var selection: EmbeddedTailnetID?

    var body: some View {
        #if !CHINA_BUILD
        let nodes = EmbeddedTailnets.shared.nodes
        if TailnetRouting.shared.state.rootshellOnly || selection != nil {
            Picker("Embedded tailnet", selection: $selection) {
                Text("Automatic").tag(EmbeddedTailnetID?.none)
                if TailnetRouting.shared.state.rootshellOnly {
                    Text("Primary").tag(EmbeddedTailnetID.primary)
                    ForEach(nodes, id: \.profile.id) { node in
                        Text(node.profile.name).tag(EmbeddedTailnetID.additional(node.profile.id))
                    }
                }
                if let selection,
                    !TailnetRouting.shared.state.rootshellOnly
                        || (selection.profile != nil && !nodes.contains(where: { $0.profile.id == selection.profile }))
                {
                    Text("Unavailable").tag(selection)
                }
            }
        }
        #else
        if selection != nil {
            Button("Clear unavailable tailnet") { selection = nil }
        }
        #endif
    }
}
