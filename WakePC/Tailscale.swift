import UIKit

/// Allumage de Tailscale depuis l'app.
/// iOS ne permet pas à une app d'allumer le VPN d'une autre directement :
/// on lance un raccourci « Activer Tailscale » (action « Connect » de Tailscale)
/// qui revient ensuite dans l'app.
enum Tailscale {
    static let shortcutName = "Activer Tailscale"

    @MainActor
    static func activateViaShortcut() {
        var components = URLComponents()
        components.scheme = "shortcuts"
        components.host = "x-callback-url"
        components.path = "/run-shortcut"
        components.queryItems = [
            URLQueryItem(name: "name", value: shortcutName),
            URLQueryItem(name: "x-success", value: "wakepc://tailscale"),
            URLQueryItem(name: "x-cancel", value: "wakepc://tailscale"),
            URLQueryItem(name: "x-error", value: "wakepc://tailscale"),
        ]
        guard let url = components.url else { return }
        UIApplication.shared.open(url)
    }
}
