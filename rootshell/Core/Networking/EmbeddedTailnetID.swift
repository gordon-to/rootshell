import Foundation

nonisolated enum EmbeddedTailnetID: Hashable, Codable, Sendable {
    case primary
    case additional(UUID)

    var profile: UUID? {
        if case .additional(let id) = self { return id }
        return nil
    }

    var identifier: String { profile?.uuidString ?? "primary" }

    func scopedHost(_ host: String) -> String {
        "\(host)@tailnet-\(identifier)"
    }

    static var unavailable: any LocalizedError { Unavailable() }

    struct RouteConflict: LocalizedError {
        var errorDescription: String? {
            String(localized: "Choose Automatic for the embedded tailnet or remove the SSH jump host.")
        }
    }

    private struct Unavailable: LocalizedError {
        var errorDescription: String? {
            String(localized: "The selected tailnet is unavailable. Check rootshell Only in Tailscale settings.")
        }
    }
}
