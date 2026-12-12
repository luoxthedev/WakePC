import Foundation

// MARK: - Réglages de l'agent PC

/// Adresse Tailscale du PC, port et code d'accès de l'agent.
struct AgentSettings: Equatable {
    var host: String
    var port: Int
    var token: String

    var isConfigured: Bool { !host.trimmingCharacters(in: .whitespaces).isEmpty && !token.isEmpty }

    static let defaultPort = 47115

    static func load() -> AgentSettings {
        let d = UserDefaults.standard
        let port = d.integer(forKey: "agentPort")
        return AgentSettings(
            host: d.string(forKey: "agentHost") ?? "",
            port: port == 0 ? defaultPort : port,
            token: Keychain.load(account: Keychain.agentAccount) ?? ""
        )
    }

    func save() {
        let d = UserDefaults.standard
        d.set(host.trimmingCharacters(in: .whitespaces), forKey: "agentHost")
        d.set(port, forKey: "agentPort")
        let cleaned = token.trimmingCharacters(in: .whitespaces).uppercased()
        if cleaned.isEmpty {
            Keychain.delete(account: Keychain.agentAccount)
        } else {
            Keychain.save(cleaned, account: Keychain.agentAccount)
        }
    }
}

// MARK: - Commandes d'alimentation

enum PowerAction: String, CaseIterable, Identifiable {
    case sleep, restart, shutdown

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sleep: return "Veille"
        case .restart: return "Redémarrer"
        case .shutdown: return "Éteindre"
        }
    }

    var icon: String {
        switch self {
        case .sleep: return "moon.fill"
        case .restart: return "arrow.clockwise"
        case .shutdown: return "power"
        }
    }

    var question: String {
        switch self {
        case .sleep: return "Mettre \(Config.pcName) en veille ?"
        case .restart: return "Redémarrer \(Config.pcName) ?"
        case .shutdown: return "Éteindre \(Config.pcName) ?"
        }
    }

    var warning: String {
        switch self {
        case .sleep: return "Tu pourras le réveiller avec le bouton d'allumage."
        case .restart, .shutdown: return "Les applis ouvertes sur le PC seront fermées sans enregistrer."
        }
    }

    var done: String {
        switch self {
        case .sleep: return "Le PC se met en veille."
        case .restart: return "Le PC redémarre."
        case .shutdown: return "Le PC s'éteint."
        }
    }
}

// MARK: - Données renvoyées par l'agent

struct PCStats: Decodable {
    struct CPU: Decodable {
        let name: String
        let load: Double?
        let temperature: Double?
        let clockMHz: Double?
        let powerW: Double?
        let coreLoads: [Double]
    }

    struct GPU: Decodable, Identifiable {
        var id: String { name }
        let name: String
        let load: Double?
        let temperature: Double?
        let hotSpot: Double?
        let clockMHz: Double?
        let memoryUsedMB: Double?
        let memoryTotalMB: Double?
        let powerW: Double?
        let fanRpm: Double?
        let fanPercent: Double?
    }

    struct Memory: Decodable {
        let usedGB: Double
        let totalGB: Double
        let load: Double
    }

    struct Drive: Decodable, Identifiable {
        var id: String { name }
        let name: String
        let label: String?
        let totalGB: Double
        let freeGB: Double
        var usedFraction: Double { totalGB > 0 ? (totalGB - freeGB) / totalGB : 0 }
    }

    struct Storage: Decodable, Identifiable {
        var id: String { name }
        let name: String
        let temperature: Double?
    }

    struct Fan: Decodable, Identifiable {
        var id: String { name }
        let name: String
        let rpm: Double
    }

    struct Network: Decodable {
        let downBytesPerSec: Double
        let upBytesPerSec: Double
    }

    let version: String
    let hostname: String
    let uptimeSeconds: Double
    let cpu: CPU?
    let gpus: [GPU]
    let memory: Memory?
    let drives: [Drive]
    let storage: [Storage]
    let fans: [Fan]
    let network: Network
    let sensorsDriver: Bool
}

// MARK: - Client HTTP (via Tailscale)

enum AgentError: LocalizedError {
    case notConfigured, unauthorized, unreachable, agentTooOld, badResponse(Int)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Agent PC pas encore configuré."
        case .unauthorized: return "Code d'accès refusé par le PC."
        case .unreachable: return "PC injoignable. Tailscale est bien activé sur l'iPhone ?"
        case .agentTooOld: return "L'agent du PC doit se mettre à jour (clic droit sur l'icône > Rechercher une mise à jour)."
        case .badResponse(let code): return "Réponse inattendue du PC (\(code))."
        }
    }
}

struct AgentClient {
    let settings: AgentSettings

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 6
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    func stats() async throws -> PCStats {
        let data = try await send(path: "/api/stats", method: "GET", expect: 200)
        return try JSONDecoder().decode(PCStats.self, from: data)
    }

    func power(_ action: PowerAction) async throws {
        _ = try await send(path: "/api/power?action=\(action.rawValue)", method: "POST", expect: 202)
    }

    private func send(path: String, method: String, expect: Int) async throws -> Data {
        guard settings.isConfigured else { throw AgentError.notConfigured }
        var host = settings.host.trimmingCharacters(in: .whitespaces)
        if host.contains(":") && !host.hasPrefix("[") { host = "[\(host)]" } // IPv6
        guard let url = URL(string: "http://\(host):\(settings.port)\(path)") else {
            throw AgentError.notConfigured
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(settings.token)", forHTTPHeaderField: "Authorization")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: request)
        } catch {
            throw AgentError.unreachable
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw AgentError.unauthorized }
        if code == 404 && method == "POST" { throw AgentError.agentTooOld }
        guard code == expect else { throw AgentError.badResponse(code) }
        return data
    }
}
