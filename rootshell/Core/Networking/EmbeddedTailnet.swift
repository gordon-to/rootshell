import Foundation
import Observation

extension EmbeddedTailnetID {
    @MainActor
    var displayName: String {
        #if !CHINA_BUILD
        switch self {
        case .primary: return String(localized: "Primary")
        case .additional(let id):
            if let node = EmbeddedTailnets.shared.nodes.first(where: { $0.profile.id == id }) {
                return node.profile.name
            }
        }
        #endif
        return String(localized: "Unavailable tailnet")
    }

    func resolve(_ host: String) async throws -> String {
        #if !CHINA_BUILD
        try await EmbeddedTailnets.shared.prepare(self)
        try Task.checkCancellation()
        if let ip = await TailnetGo.resolve(host, profile: profile) { return ip }
        throw TailnetGo.GoError(message: String(localized: "\(host) is unreachable on the selected tailnet."))
        #else
        throw Self.unavailable
        #endif
    }
}

#if !CHINA_BUILD
nonisolated struct EmbeddedTailnet: Identifiable, Codable, Sendable {
    let id: UUID
    let name: String
    let controlURL: String
    let acceptRoutes: Bool
}

@MainActor
@Observable
final class EmbeddedTailnets {
    static let shared = EmbeddedTailnets()
    private static let key = "embeddedTailnets"
    private(set) var nodes: [EmbeddedTailnetNode]
    private var stopping = false

    private init() {
        let profiles =
            UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([EmbeddedTailnet].self, from: $0) } ?? []
        nodes = profiles.map { EmbeddedTailnetNode(profile: $0) }
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(nodes.map(\.profile)), forKey: Self.key)
    }

    func add(_ profile: EmbeddedTailnet) -> EmbeddedTailnetNode {
        let node = EmbeddedTailnetNode(profile: profile)
        nodes.append(node)
        save()
        return node
    }

    func remove(_ node: EmbeddedTailnetNode) async {
        nodes.removeAll { $0 === node }
        save()
        await node.stop(logout: true)
        TailnetKeychainState.deleteAll(profile: node.profile.id)
        if let directory = node.directory { try? FileManager.default.removeItem(at: directory) }
    }

    func startAll() {
        for node in nodes {
            Task { try? await node.start() }
        }
    }

    func stopAll() async {
        stopping = true
        for node in nodes { await node.stop() }
        stopping = false
    }

    func prepare(_ selection: EmbeddedTailnetID) async throws {
        guard !stopping, TailnetRouting.shared.state.enabled else { throw EmbeddedTailnetID.unavailable }
        switch selection {
        case .primary:
            guard await TailnetInAppEngine.shared.ensureRunning() else { throw EmbeddedTailnetID.unavailable }
        case .additional(let id):
            guard let node = nodes.first(where: { $0.profile.id == id }) else { throw EmbeddedTailnetID.unavailable }
            try await node.start()
            let deadline = ContinuousClock.now + .seconds(10)
            while node.started, node.status?.isRunning != true, node.status?.needsLogin != true,
                ContinuousClock.now < deadline
            {
                try await Task.sleep(for: .milliseconds(100))
            }
            guard node.status?.isRunning == true else { throw EmbeddedTailnetID.unavailable }
        }
    }

    func canStart(_ node: EmbeddedTailnetNode) -> Bool {
        !stopping && TailnetRouting.shared.state.enabled && nodes.contains { $0 === node }
    }
}

@MainActor
@Observable
final class EmbeddedTailnetNode {
    let profile: EmbeddedTailnet
    private(set) var status: TailnetStatus?
    private(set) var runningGeneration: UInt64 = 0
    private(set) var started = false
    private(set) var error: String?
    private var generation = 0
    private var starting: Task<Void, Error>?
    private var stopping: Task<Void, Never>?
    private let webAuth = ASWebAuthSessionProvider()
    private var wantsLogin = false

    init(profile: EmbeddedTailnet) {
        self.profile = profile
    }

    var directory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("tailnet-\(profile.id.uuidString)", isDirectory: true)
    }

    func start(authKey: String = "") async throws {
        guard EmbeddedTailnets.shared.canStart(self), stopping == nil else { throw EmbeddedTailnetID.unavailable }
        if let starting { return try await starting.value }
        if started { return }
        generation += 1
        let current = generation
        let task = Task { [self] in
            try await TailnetInAppEngine.shared.start()
            try Task.checkCancellation()
            guard EmbeddedTailnets.shared.canStart(self) else { throw EmbeddedTailnetID.unavailable }
            let config: [String: Any] = [
                "hostname": TailnetInAppEngine.defaultHostname,
                "acceptRoutes": profile.acceptRoutes,
                "controlURL": profile.controlURL,
                "authKey": authKey,
                "stateDir": directory?.path ?? "",
            ]
            let json = String(decoding: try JSONSerialization.data(withJSONObject: config), as: UTF8.self)
            let callback = TailnetGoCallback { [weak self] status in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == current else { return }
                    self.apply(status)
                }
            }
            try await TailnetGo.start(
                configJSON: json, store: TailnetGoStateStore(profile: profile.id), callback: callback)
            started = true
        }
        starting = task
        defer { starting = nil }
        do {
            try await task.value
            error = nil
        } catch {
            if generation == current { self.error = error.localizedDescription }
            throw error
        }
    }

    func signIn(authKey: String = "") async {
        do {
            try await start(authKey: authKey)
            guard stopping == nil, !Task.isCancelled, status?.isRunning != true else { return }
            if authKey.isEmpty {
                wantsLogin = true
                try await TailnetGo.login(profile: profile.id)
                presentLoginIfNeeded()
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func apply(_ newStatus: TailnetStatus) {
        let wasRunning = status?.isRunning == true
        status = newStatus
        error = newStatus.error
        if newStatus.isRunning {
            wantsLogin = false
            webAuth.cancel()
            if !wasRunning {
                runningGeneration &+= 1
                NotificationCenter.default.post(
                    name: TailnetInAppEngine.didBecomeRunningNotification, object: profile.id)
            }
        } else {
            presentLoginIfNeeded()
        }
    }

    private func presentLoginIfNeeded() {
        guard wantsLogin, let raw = status?.authURL, let url = URL(string: raw), !raw.isEmpty else { return }
        wantsLogin = false
        let current = generation
        Task {
            guard current == generation, status?.isRunning != true else { return }
            _ = try? await webAuth.startSession(authorizationURL: url, callbackURLScheme: "rootshell")
        }
    }

    func stop(logout: Bool = false) async {
        if let stopping { return await stopping.value }
        generation += 1
        wantsLogin = false
        webAuth.cancel()
        starting?.cancel()
        let task = Task {
            try? await starting?.value
            if started {
                if logout { try? await TailnetGo.logout(profile: profile.id) }
                await TailnetGo.stop(profile: profile.id)
            }
            started = false
            status = nil
            error = nil
        }
        stopping = task
        await task.value
        stopping = nil
    }
}
#endif
