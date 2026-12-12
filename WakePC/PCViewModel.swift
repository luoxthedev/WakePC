import Foundation

@MainActor
final class PCViewModel: ObservableObject {
    enum PCState: Equatable {
        case unknown, online, offline, waking, stopping
    }

    @Published var state: PCState = .unknown
    @Published var authorized: Bool
    @Published var busy = false
    @Published var message: String?
    /// Petit message de confirmation (« Le PC s'éteint. »), affiché quelques secondes
    @Published var toast: String?
    @Published var lastCheck: Date?
    @Published var lastSeen: Date?
    /// Change à chaque action réussie : déclenche le retour haptique
    @Published var successTick = 0

    // Perfs du PC (agent via Tailscale)
    @Published var agentSettings = AgentSettings.load()
    @Published var stats: PCStats?
    @Published var statsDate: Date?
    @Published var agentMessage: String?
    @Published var cpuHistory: [Double] = []
    @Published var gpuHistory: [Double] = []
    private let historyLength = 60

    /// Freebox + PC choisis dans l'écran de configuration
    @Published private(set) var config: AppConfig?
    @Published var showSetup: Bool
    private var client: FreeboxClient?
    /// Après un réveil : « Démarrage… » pendant 2 minutes max
    private var wakeDeadline: Date?
    /// Après « Éteindre » / « Veille » : « Extinction… » le temps que la Freebox s'en rende compte
    private var stopDeadline: Date?
    /// Juste après une commande, l'agent répond encore quelques secondes : on l'ignore
    private var ignoreAgentUntil: Date?

    init() {
        let config = AppConfig.load()
        self.config = config
        authorized = Keychain.load() != nil
        showSetup = !(config?.isComplete ?? false)
        if let config, config.isComplete {
            client = FreeboxClient(host: config.freeboxHost, port: config.freeboxPort)
        }
    }

    var pcName: String { config?.pcName ?? "Ton PC" }
    var freeboxHost: String { config?.freeboxHost ?? "" }

    /// Enregistre la configuration choisie et repart de zéro avec la nouvelle Freebox / le nouveau PC.
    func applyConfig(_ newConfig: AppConfig) {
        newConfig.save()
        config = newConfig
        client = FreeboxClient(host: newConfig.freeboxHost, port: newConfig.freeboxPort)
        authorized = Keychain.load() != nil
        state = .unknown
        wakeDeadline = nil
        stopDeadline = nil
        lastSeen = nil
        lastCheck = nil
        message = nil
        clearStats()
        showSetup = false
    }

    // MARK: - État (Freebox)

    func refresh() async {
        guard authorized, let client, let config else { return }
        do {
            let host = try await client.hostStatus(mac: config.pcMac)
            let online = host?.isOnline() ?? false
            lastSeen = host?.lastSeen
            let now = Date()

            if let stop = stopDeadline, stop > now {
                state = online ? .stopping : .offline
                if !online { stopDeadline = nil }
            } else if online || agentAnswered {
                state = .online
                wakeDeadline = nil
                stopDeadline = nil
            } else if let deadline = wakeDeadline, deadline > now {
                state = .waking
            } else {
                state = .offline
                wakeDeadline = nil
                stopDeadline = nil
            }
            lastCheck = now
            if !busy { message = nil }
        } catch FreeboxError.notAuthorized {
            authorized = false
            state = .unknown
        } catch {
            message = error.localizedDescription
        }
    }

    func authorize() async {
        busy = true
        defer { busy = false }
        message = "Valide sur l'écran du Freebox Server (flèche droite puis OK)."
        do {
            guard let client else { throw NotConfiguredError() }
            try await client.authorize()
            authorized = true
            message = nil
            await refresh()
        } catch {
            message = error.localizedDescription
        }
    }

    func wake() async {
        busy = true
        defer { busy = false }
        do {
            guard let client, let config else { throw NotConfiguredError() }
            try await client.wake(mac: config.pcMac)
            wakeDeadline = Date().addingTimeInterval(120)
            stopDeadline = nil
            state = .waking
            message = nil
            successTick += 1
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: - Éteindre / redémarrer / veille (agent)

    func power(_ action: PowerAction) async {
        busy = true
        defer { busy = false }
        do {
            try await AgentClient(settings: agentSettings).power(action)
            let now = Date()
            ignoreAgentUntil = now.addingTimeInterval(25)
            clearStats()
            switch action {
            case .restart:
                state = .waking
                wakeDeadline = now.addingTimeInterval(180)
            case .shutdown, .sleep:
                state = .stopping
                stopDeadline = now.addingTimeInterval(150)
                wakeDeadline = nil
            }
            message = nil
            successTick += 1
            showToast(action.done)
        } catch {
            message = error.localizedDescription
        }
    }

    private func showToast(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if toast == text { toast = nil }
        }
    }

    // MARK: - Perfs (agent)

    /// Vrai si l'agent a répondu il y a moins de 10 s : le PC est forcément allumé.
    private var agentAnswered: Bool {
        guard let date = statsDate else { return false }
        return Date().timeIntervalSince(date) < 10
    }

    var canControlPower: Bool { agentSettings.isConfigured && stats != nil && !busy }

    func refreshStats() async {
        guard agentSettings.isConfigured else {
            stats = nil
            return
        }
        // Inutile d'interroger un PC éteint ou qui s'éteint
        guard state != .offline, state != .stopping else {
            clearStats()
            agentMessage = nil
            return
        }
        if let until = ignoreAgentUntil, until > Date() { return }
        do {
            let new = try await AgentClient(settings: agentSettings).stats()
            stats = new
            statsDate = Date()
            agentMessage = nil
            if state != .online {
                state = .online
                wakeDeadline = nil
            }
            append(new.cpu?.load, to: &cpuHistory)
            append(new.gpus.first?.load, to: &gpuHistory)
        } catch {
            if state == .online {
                agentMessage = error.localizedDescription
            }
            if !agentAnswered { stats = nil }
        }
    }

    func saveAgentSettings(_ settings: AgentSettings) {
        settings.save()
        agentSettings = AgentSettings.load()
        clearStats()
        agentMessage = nil
    }

    private func clearStats() {
        stats = nil
        statsDate = nil
        cpuHistory = []
        gpuHistory = []
    }

    private func append(_ value: Double?, to history: inout [Double]) {
        guard let value else { return }
        history.append(value)
        if history.count > historyLength { history.removeFirst(history.count - historyLength) }
    }

    func forget() {
        if let client { client.forget() } else { Keychain.delete() }
        authorized = false
        state = .unknown
        message = nil
    }
}
