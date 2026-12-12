import AppIntents
import Foundation

// Actions Siri / Raccourcis / Spotlight / bouton Action.

/// Config de la Freebox et du PC, ou erreur « ouvre l'app pour configurer ».
private func requireConfig() throws -> AppConfig {
    guard let config = AppConfig.load(), config.isComplete else { throw NotConfiguredError() }
    return config
}

// MARK: - Allumer

struct WakePCIntent: AppIntent {
    static var title: LocalizedStringResource = "Allumer le PC"
    static var description = IntentDescription("Envoie le signal de réveil au PC via la Freebox, même hors de chez toi.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let config = try requireConfig()
        let client = FreeboxClient(host: config.freeboxHost, port: config.freeboxPort)
        try await client.wake(mac: config.pcMac)
        return .result(dialog: "Signal envoyé, \(config.pcName) démarre.")
    }
}

// MARK: - Éteindre / veille / redémarrer (agent PC, avec confirmation)

private func runPower(_ action: PowerAction) async throws -> String {
    _ = try requireConfig()
    try await AgentClient(settings: AgentSettings.load()).power(action)
    return action.done
}

struct ShutdownPCIntent: AppIntent {
    static var title: LocalizedStringResource = "Éteindre le PC"
    static var description = IntentDescription("Éteint le PC (les applis ouvertes sont fermées). Demande confirmation.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await requestConfirmation(result: .result(dialog: "\(PowerAction.shutdown.question)"))
        let done = try await runPower(.shutdown)
        return .result(dialog: "\(done)")
    }
}

struct SleepPCIntent: AppIntent {
    static var title: LocalizedStringResource = "Mettre le PC en veille"
    static var description = IntentDescription("Met le PC en veille. Demande confirmation.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await requestConfirmation(result: .result(dialog: "\(PowerAction.sleep.question)"))
        let done = try await runPower(.sleep)
        return .result(dialog: "\(done)")
    }
}

struct RestartPCIntent: AppIntent {
    static var title: LocalizedStringResource = "Redémarrer le PC"
    static var description = IntentDescription("Redémarre le PC (les applis ouvertes sont fermées). Demande confirmation.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await requestConfirmation(result: .result(dialog: "\(PowerAction.restart.question)"))
        let done = try await runPower(.restart)
        return .result(dialog: "\(done)")
    }
}

// MARK: - État

struct PCStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "État du PC"
    static var description = IntentDescription("Dit si le PC est allumé, avec ses perfs si l'agent répond.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let config = try requireConfig()
        let settings = AgentSettings.load()
        if settings.isConfigured, let stats = try? await AgentClient(settings: settings).stats() {
            return .result(dialog: "\(Self.describe(stats, name: config.pcName))")
        }
        let client = FreeboxClient(host: config.freeboxHost, port: config.freeboxPort)
        let online = try await client.hostStatus(mac: config.pcMac)?.isOnline() ?? false
        let text = online ? "\(config.pcName) est allumé." : "\(config.pcName) est éteint."
        return .result(dialog: "\(text)")
    }

    private static func describe(_ stats: PCStats, name: String) -> String {
        var parts = ["\(name) est allumé"]
        if let cpu = stats.cpu, let load = cpu.load {
            var s = "CPU \(Int(load.rounded())) %"
            if let t = cpu.temperature { s += " (\(Int(t.rounded())) °C)" }
            parts.append(s)
        }
        if let gpu = stats.gpus.first, let load = gpu.load {
            var s = "GPU \(Int(load.rounded())) %"
            if let t = gpu.temperature { s += " (\(Int(t.rounded())) °C)" }
            parts.append(s)
        }
        if let mem = stats.memory {
            let used = String(format: "%.1f", mem.usedGB).replacingOccurrences(of: ".", with: ",")
            parts.append("RAM \(used)/\(Int(mem.totalGB.rounded())) Go")
        }
        return parts.joined(separator: " · ") + "."
    }
}

// MARK: - Phrases Siri

struct WakePCShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: WakePCIntent(),
            phrases: [
                "Allume mon PC avec \(.applicationName)",
                "Réveille mon PC avec \(.applicationName)",
            ],
            shortTitle: "Allumer le PC",
            systemImageName: "power"
        )
        AppShortcut(
            intent: ShutdownPCIntent(),
            phrases: ["Éteins mon PC avec \(.applicationName)"],
            shortTitle: "Éteindre le PC",
            systemImageName: "power.circle"
        )
        AppShortcut(
            intent: SleepPCIntent(),
            phrases: ["Mets mon PC en veille avec \(.applicationName)"],
            shortTitle: "Mettre en veille",
            systemImageName: "moon.fill"
        )
        AppShortcut(
            intent: RestartPCIntent(),
            phrases: ["Redémarre mon PC avec \(.applicationName)"],
            shortTitle: "Redémarrer le PC",
            systemImageName: "arrow.clockwise"
        )
        AppShortcut(
            intent: PCStatusIntent(),
            phrases: ["État de mon PC avec \(.applicationName)"],
            shortTitle: "État du PC",
            systemImageName: "desktopcomputer"
        )
    }
}
