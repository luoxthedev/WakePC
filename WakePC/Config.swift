import Foundation

/// Identifiant technique de l'app.
/// Ne pas changer : la Freebox lie son autorisation à cet `app_id`, et le trousseau iOS l'utilise aussi.
/// Le changer obligerait chaque utilisateur à réautoriser l'app sur sa Freebox.
enum AppIdentity {
    static let id = "fr.luox.wakepc"
}

/// Réglages de l'installation (Freebox + PC), saisis dans l'app au premier lancement.
struct AppConfig: Codable, Equatable {
    /// Adresse d'accès à distance de la Freebox (ex. monnom.freeboxos.fr)
    var freeboxHost: String
    /// Port HTTPS de l'accès à distance
    var freeboxPort: Int
    /// Nom du PC (affichage)
    var pcName: String
    /// Adresse MAC de la carte réseau du PC (AA:BB:CC:DD:EE:FF)
    var pcMac: String

    private static let key = "appConfig"

    var isComplete: Bool {
        !freeboxHost.trimmingCharacters(in: .whitespaces).isEmpty
            && (1...65535).contains(freeboxPort)
            && !pcName.trimmingCharacters(in: .whitespaces).isEmpty
            && MACAddress.normalize(pcMac) != nil
    }

    static func load() -> AppConfig? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(AppConfig.self, from: data)
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

/// Nom du PC à afficher, même avant la configuration.
enum Config {
    static var pcName: String {
        let name = AppConfig.load()?.pcName.trimmingCharacters(in: .whitespaces) ?? ""
        return name.isEmpty ? "ton PC" : name
    }
}

/// Erreur quand l'app n'est pas encore configurée (raccourcis Siri, etc.).
struct NotConfiguredError: LocalizedError {
    var errorDescription: String? { "Ouvre l'app pour configurer ta Freebox et ton PC." }
}

enum MACAddress {
    /// « aa-bb-cc-dd-ee-ff », « aabb.ccdd.eeff »… → « AA:BB:CC:DD:EE:FF ». `nil` si invalide.
    static func normalize(_ raw: String) -> String? {
        let hex = raw.uppercased().filter { !":-. ".contains($0) }
        guard hex.count == 12, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        var pairs: [String] = []
        var index = hex.startIndex
        for _ in 0..<6 {
            let next = hex.index(index, offsetBy: 2)
            pairs.append(String(hex[index..<next]))
            index = next
        }
        return pairs.joined(separator: ":")
    }
}
