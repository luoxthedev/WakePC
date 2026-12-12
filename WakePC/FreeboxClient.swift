import Foundation
import CryptoKit

enum FreeboxError: LocalizedError {
    case api(code: String?, message: String?)
    case badResponse
    case notAuthorized
    case authorizationDenied
    case authorizationTimeout

    var errorDescription: String? {
        switch self {
        case .api(let code, let message):
            if code == "insufficient_rights" {
                return "Droits insuffisants. Dans Freebox OS › Gestion des accès › Applications, coche « Modification des réglages de la Freebox » pour cette app."
            }
            return message ?? code ?? "Erreur de la Freebox."
        case .badResponse:
            return "Réponse inattendue de la Freebox."
        case .notAuthorized:
            return "L'app n'est pas encore autorisée sur la Freebox."
        case .authorizationDenied:
            return "Autorisation refusée sur l'écran de la Freebox."
        case .authorizationTimeout:
            return "Pas de validation sur l'écran de la Freebox à temps. Réessaie."
        }
    }
}

/// Enveloppe standard des réponses de l'API Freebox : { success, result, msg, error_code }
private struct Envelope<T: Decodable>: Decodable {
    let success: Bool
    let result: T?
    let msg: String?
    let errorCode: String?

    enum CodingKeys: String, CodingKey {
        case success, result, msg
        case errorCode = "error_code"
    }
}

struct NoResult: Decodable {}

/// Un appareil vu par la Freebox (Périphériques réseau).
struct LanHost: Decodable, Identifiable {
    struct L2: Decodable {
        let id: String?
        let type: String?
    }

    struct AccessPoint: Decodable {
        let connectivityType: String?

        enum CodingKeys: String, CodingKey {
            case connectivityType = "connectivity_type"
        }
    }

    struct L3: Decodable {
        let addr: String?
        let reachable: Bool?
        let lastTimeReachable: Int?

        enum CodingKeys: String, CodingKey {
            case addr, reachable
            case lastTimeReachable = "last_time_reachable"
        }
    }

    let hostId: String?
    let reachable: Bool?
    let active: Bool?
    let primaryName: String?
    let vendorName: String?
    let hostType: String?
    let lastActivity: Int?
    let lastTimeReachable: Int?
    let l2ident: L2?
    let accessPoint: AccessPoint?
    let l3connectivities: [L3]?

    enum CodingKeys: String, CodingKey {
        case reachable, active, l2ident, l3connectivities
        case hostId = "id"
        case primaryName = "primary_name"
        case vendorName = "vendor_name"
        case hostType = "host_type"
        case lastActivity = "last_activity"
        case lastTimeReachable = "last_time_reachable"
        case accessPoint = "access_point"
    }

    var id: String { hostId ?? mac ?? UUID().uuidString }

    /// Adresse MAC (AA:BB:CC:DD:EE:FF) si la box la donne.
    var mac: String? {
        if let raw = l2ident?.id, let mac = MACAddress.normalize(raw) { return mac }
        if let hostId, hostId.hasPrefix("ether-") { return MACAddress.normalize(String(hostId.dropFirst(6))) }
        return nil
    }

    /// Branché en câble (le Wake-on-LAN marche surtout en Ethernet).
    var isEthernet: Bool { accessPoint?.connectivityType == "ethernet" }

    var displayName: String {
        let name = primaryName?.trimmingCharacters(in: .whitespaces) ?? ""
        return name.isEmpty ? (vendorName ?? "Appareil inconnu") : name
    }

    /// Dernière fois que la Freebox a vu le PC répondre.
    var lastSeen: Date? {
        let stamps = (l3connectivities ?? []).compactMap(\.lastTimeReachable) + [lastTimeReachable].compactMap { $0 }
        guard let latest = stamps.max(), latest > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(latest))
    }

    /// La Freebox garde « reachable » un moment après l'extinction :
    /// on considère le PC allumé seulement s'il a répondu récemment.
    func isOnline(maxAge: TimeInterval = 90) -> Bool {
        guard reachable == true else { return false }
        guard let lastSeen else { return true } // pas d'horodatage : on fait confiance à la box
        return Date().timeIntervalSince(lastSeen) < maxAge
    }
}

/// Réponse de /api_version.
struct FreeboxInfo: Decodable {
    let apiVersion: String?
    let deviceName: String?
    let boxModelName: String?

    enum CodingKeys: String, CodingKey {
        case apiVersion = "api_version"
        case deviceName = "device_name"
        case boxModelName = "box_model_name"
    }

    var displayName: String { boxModelName ?? deviceName ?? "Freebox" }
}

/// Client minimal pour l'API de Freebox OS.
final class FreeboxClient {
    static let appId = AppIdentity.id

    private let baseURL: URL
    private let urlSession: URLSession
    private var apiPrefix: String?
    private var sessionToken: String?

    init(host: String, port: Int) {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.port = port
        baseURL = components.url!

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        urlSession = URLSession(configuration: config)
    }

    var isAuthorized: Bool { Keychain.load() != nil }

    func forget() {
        Keychain.delete()
        sessionToken = nil
    }

    // MARK: - Fonctions utiles

    /// État du PC tel que la Freebox le voit. `nil` si la box ne le connaît pas.
    func hostStatus(mac: String) async throws -> LanHost? {
        let id = "ether-" + mac.lowercased()
        do {
            return try await call("GET", "lan/browser/pub/\(id)/")
        } catch FreeboxError.api(let code, _) where code == "nodev" || code == "noent" {
            return nil
        }
    }

    /// Tous les appareils connus de la Freebox (Périphériques réseau).
    func lanHosts() async throws -> [LanHost] {
        let hosts: [LanHost]? = try await call("GET", "lan/browser/pub/")
        return hosts ?? []
    }

    /// Infos publiques de la box (sans authentification) : sert à vérifier l'adresse.
    func apiVersion() async throws -> FreeboxInfo {
        let (data, response) = try await urlSession.data(from: baseURL.appendingPathComponent("api_version"))
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let info = try? JSONDecoder().decode(FreeboxInfo.self, from: data) else {
            throw FreeboxError.badResponse
        }
        return info
    }

    /// Demande à la Freebox d'envoyer le paquet magique Wake-on-LAN.
    func wake(mac: String) async throws {
        let _: NoResult? = try await call("POST", "lan/wol/pub/", body: [
            "mac": mac.uppercased(),
            "password": "",
        ])
    }

    /// Demande l'autorisation : il faut valider sur l'écran du Freebox Server.
    func authorize() async throws {
        struct Authorization: Decodable {
            let app_token: String
            let track_id: Int
        }
        struct Track: Decodable {
            let status: String
        }

        guard let auth: Authorization = try await call("POST", "login/authorize/", body: [
            "app_id": Self.appId,
            "app_name": "Réveil PC",
            "app_version": "1.0",
            "device_name": "iPhone",
        ], authenticated: false) else { throw FreeboxError.badResponse }

        // On attend la validation (jusqu'à 2 minutes)
        for _ in 0..<60 {
            try await Task.sleep(nanoseconds: 2_000_000_000)
            guard let track: Track = try await call("GET", "login/authorize/\(auth.track_id)", authenticated: false) else { continue }
            switch track.status {
            case "granted":
                Keychain.save(auth.app_token)
                sessionToken = nil
                return
            case "denied":
                throw FreeboxError.authorizationDenied
            case "timeout":
                throw FreeboxError.authorizationTimeout
            default:
                continue // "pending" ou "unknown"
            }
        }
        throw FreeboxError.authorizationTimeout
    }

    // MARK: - Session

    /// Ouvre une session : password = HMAC-SHA1(app_token, challenge)
    private func openSession() async throws {
        guard let appToken = Keychain.load() else { throw FreeboxError.notAuthorized }

        struct Login: Decodable { let challenge: String }
        struct Session: Decodable { let session_token: String }

        guard let login: Login = try await call("GET", "login/", authenticated: false) else {
            throw FreeboxError.badResponse
        }

        let key = SymmetricKey(data: Data(appToken.utf8))
        let mac = HMAC<Insecure.SHA1>.authenticationCode(for: Data(login.challenge.utf8), using: key)
        let password = mac.map { String(format: "%02x", $0) }.joined()

        do {
            guard let session: Session = try await call("POST", "login/session/", body: [
                "app_id": Self.appId,
                "password": password,
            ], authenticated: false) else { throw FreeboxError.badResponse }
            sessionToken = session.session_token
        } catch FreeboxError.api(let code, _) where code == "invalid_token" {
            // Autorisation révoquée côté Freebox : il faudra la redemander
            Keychain.delete()
            throw FreeboxError.notAuthorized
        }
    }

    // MARK: - Réseau

    /// Trouve la version de l'API supportée par la box (ex. /api/v12/).
    private func prefix() async throws -> String {
        if let apiPrefix { return apiPrefix }

        struct Version: Decodable {
            let api_base_url: String
            let api_version: String
        }
        let (data, _) = try await urlSession.data(from: baseURL.appendingPathComponent("api_version"))
        let version = try JSONDecoder().decode(Version.self, from: data)
        let major = version.api_version.split(separator: ".").first.map(String.init) ?? "8"
        let value = "\(version.api_base_url)v\(major)/"
        apiPrefix = value
        return value
    }

    private func call<T: Decodable>(
        _ method: String,
        _ path: String,
        body: [String: Any]? = nil,
        authenticated: Bool = true,
        retry: Bool = true
    ) async throws -> T? {
        let prefix = try await prefix()
        if authenticated && sessionToken == nil {
            try await openSession()
        }

        guard let url = URL(string: prefix + path, relativeTo: baseURL) else {
            throw FreeboxError.badResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if authenticated, let sessionToken {
            request.setValue(sessionToken, forHTTPHeaderField: "X-Fbx-App-Auth")
        }

        let (data, _) = try await urlSession.data(for: request)
        let envelope: Envelope<T>
        do {
            envelope = try JSONDecoder().decode(Envelope<T>.self, from: data)
        } catch {
            throw FreeboxError.badResponse
        }

        if envelope.success { return envelope.result }

        // Session expirée : on en rouvre une et on réessaie une fois
        if authenticated && retry,
           envelope.errorCode == "auth_required" || envelope.errorCode == "invalid_session" {
            sessionToken = nil
            return try await call(method, path, body: body, authenticated: true, retry: false)
        }
        throw FreeboxError.api(code: envelope.errorCode, message: envelope.msg)
    }
}
