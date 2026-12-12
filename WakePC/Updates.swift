import SwiftUI

// MARK: - Recherche de mise à jour (releases GitHub publiques)

@MainActor
final class UpdateChecker: ObservableObject {
    struct Release: Equatable {
        let tag: String      // « v3.2.0 »
        let url: URL         // page de la release
    }

    /// Release plus récente que l'app installée, à afficher (nil = rien à montrer)
    @Published private(set) var available: Release?

    private static let repo = "luoxthedev/WakePC"
    private static let skippedKey = "skippedUpdateTag"
    /// « Me le rappeler à la prochaine ouverture » : masqué jusqu'au prochain retour dans l'app
    private var snoozed = false
    private var lastCheck: Date?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Appelé au lancement et à chaque retour dans l'app (au plus une requête toutes les 10 min).
    func check() async {
        if let last = lastCheck, Date().timeIntervalSince(last) < 600 { return }
        lastCheck = Date()

        guard let url = URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest") else { return }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        struct Payload: Decodable {
            let tag_name: String
            let html_url: String
            let draft: Bool?
            let prerelease: Bool?
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            let p = try JSONDecoder().decode(Payload.self, from: data)
            guard p.draft != true, p.prerelease != true, let page = URL(string: p.html_url) else { return }
            guard Self.isNewer(p.tag_name, than: currentVersion) else {
                available = nil
                return
            }
            if UserDefaults.standard.string(forKey: Self.skippedKey) == p.tag_name { return }
            if snoozed { return }
            available = Release(tag: p.tag_name, url: page)
        } catch {
            // Pas de réseau : on réessaiera au prochain retour dans l'app
            lastCheck = nil
        }
    }

    /// « Masquer » : on ne reparle plus de cette version (une plus récente réapparaîtra).
    func skip() {
        if let tag = available?.tag { UserDefaults.standard.set(tag, forKey: Self.skippedKey) }
        available = nil
    }

    /// « Me le rappeler à la prochaine ouverture »
    func remindLater() {
        snoozed = true
        available = nil
    }

    /// L'app passe en arrière-plan : la prochaine ouverture pourra de nouveau afficher la bannière.
    func appWentToBackground() {
        snoozed = false
        lastCheck = nil
    }

    /// Compare « v3.2.0 » à « 3.1.0 » nombre par nombre.
    static func isNewer(_ tag: String, than current: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                .split(separator: ".")
                .map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let a = parts(tag), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}

// MARK: - Bannière en haut de l'écran

struct UpdateBanner: View {
    @ObservedObject var checker: UpdateChecker
    @State private var askDismiss = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let release = checker.available {
            HStack(spacing: 10) {
                Button {
                    openURL(release.url)
                } label: {
                    HStack(spacing: 8) {
                        Text("⚠️")
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Mise à jour disponible : \(release.tag)")
                                .font(.subheadline.weight(.semibold))
                            Text("Touche pour ouvrir la page de téléchargement")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    askDismiss = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.bold))
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Fermer")
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .padding(.vertical, 10)
            .glassPanel(cornerRadius: 20, tint: .orange.opacity(0.25), interactive: true)
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .transition(.move(edge: .top).combined(with: .opacity))
            .confirmationDialog("Mise à jour \(release.tag)", isPresented: $askDismiss, titleVisibility: .visible) {
                Button("Me le rappeler à la prochaine ouverture") {
                    withAnimation(.smooth) { checker.remindLater() }
                }
                Button("Masquer cette version", role: .destructive) {
                    withAnimation(.smooth) { checker.skip() }
                }
                Button("Annuler", role: .cancel) {}
            }
        }
    }
}
