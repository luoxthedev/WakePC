import SwiftUI

/// Configuration au premier lancement : Freebox → autorisation → choix du PC.
struct SetupView: View {
    enum Step: Int {
        case freebox, authorize, pc
    }

    let initial: AppConfig?
    let canCancel: Bool
    let onDone: (AppConfig) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var step: Step = .freebox
    @State private var host: String
    @State private var port: String
    @State private var client: FreeboxClient?
    @State private var boxName: String?
    @State private var busy = false
    @State private var error: String?

    @State private var hosts: [LanHost] = []
    @State private var hostsError: String?
    @State private var search = ""
    @State private var pcName: String
    @State private var pcMac: String

    init(initial: AppConfig?, canCancel: Bool, onDone: @escaping (AppConfig) -> Void) {
        self.initial = initial
        self.canCancel = canCancel
        self.onDone = onDone
        _host = State(initialValue: initial?.freeboxHost ?? "")
        _port = State(initialValue: initial.map { String($0.freeboxPort) } ?? "")
        _pcName = State(initialValue: initial?.pcName ?? "")
        _pcMac = State(initialValue: initial?.pcMac ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                header
                switch step {
                case .freebox: freeboxStep
                case .authorize: authorizeStep
                case .pc: pcStep
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .glassPanel(cornerRadius: 18)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background { Backdrop(state: .unknown).ignoresSafeArea() }
        .preferredColorScheme(.dark)
        .animation(.smooth(duration: 0.35), value: step)
        .animation(.smooth(duration: 0.35), value: error)
    }

    // MARK: - En-tête

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Configuration")
                    .font(.system(.title, design: .rounded).weight(.bold))
                Text(stepTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if canCancel {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .frame(width: 42, height: 42)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassCircle(interactive: true)
            }
        }
        .padding(.top, 8)
    }

    private var stepTitle: String {
        switch step {
        case .freebox: return "Étape 1 sur 3 · Ta Freebox"
        case .authorize: return "Étape 2 sur 3 · Autorisation"
        case .pc: return "Étape 3 sur 3 · Ton PC"
        }
    }

    // MARK: - Étape 1 : adresse de la Freebox

    private var freeboxStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Accès à distance de la Freebox", systemImage: "server.rack")
                .font(.headline)

            VStack(spacing: 10) {
                TextField("monnom.freeboxos.fr", text: $host)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.URL)
                    .padding(12)
                    .glassPanel(cornerRadius: 14)
                TextField("Port HTTPS (ex. 12345)", text: $port)
                    .keyboardType(.numberPad)
                    .padding(12)
                    .glassPanel(cornerRadius: 14)
            }

            Text("Dans Freebox OS › Paramètres de la Freebox › Gestion des accès :\n• onglet « Accès à distance » : active l'accès à distance HTTPS et note le port ;\n• onglet « Nom de domaine » : crée un nom du type monnom.freeboxos.fr.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            Button {
                Task { await checkFreebox() }
            } label: {
                HStack {
                    if busy { ProgressView() }
                    Text(busy ? "Vérification…" : "Vérifier")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .glassButton(prominent: true)
            .tint(.blue)
            .disabled(busy || cleanedHost.isEmpty || portNumber == nil)
        }
        .padding(18)
        .glassPanel(cornerRadius: 26)
    }

    /// Adresse nettoyée : accepte « https://monnom.freeboxos.fr:12345/ » collé d'un coup.
    private var parsedAddress: (host: String, port: Int?) {
        var value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["https://", "http://"] where value.hasPrefix(prefix) {
            value.removeFirst(prefix.count)
        }
        if let slash = value.firstIndex(of: "/") { value = String(value[..<slash]) }
        var embeddedPort: Int?
        if let colon = value.lastIndex(of: ":"), let p = Int(value[value.index(after: colon)...]) {
            embeddedPort = p
            value = String(value[..<colon])
        }
        return (value, embeddedPort)
    }

    private var cleanedHost: String { parsedAddress.host }

    private var portNumber: Int? {
        let typed = Int(port.trimmingCharacters(in: .whitespaces))
        guard let p = typed ?? parsedAddress.port, (1...65535).contains(p) else { return nil }
        return p
    }

    private func checkFreebox() async {
        guard let portNumber else { return }
        busy = true
        error = nil
        defer { busy = false }
        let candidate = FreeboxClient(host: cleanedHost, port: portNumber)
        do {
            let info = try await candidate.apiVersion()
            boxName = info.displayName
            client = candidate
        } catch {
            self.error = "Impossible de joindre la Freebox à cette adresse. Vérifie le nom, le port et que l'accès à distance HTTPS est activé."
            return
        }

        // Déjà autorisée (mise à jour de l'app, ou changement de PC) : on saute l'étape 2
        if Keychain.load() != nil {
            do {
                hosts = try await candidate.lanHosts()
                if !hosts.contains(where: { $0.mac != nil }) {
                    hostsError = "Aucun appareil trouvé sur la Freebox. Entre le nom et l'adresse MAC à la main."
                }
                step = .pc
                return
            } catch FreeboxError.notAuthorized {
                // clé révoquée : il faut réautoriser
            } catch FreeboxError.api(let code, _) where code == "insufficient_rights" {
                step = .pc
                hostsError = "La Freebox ne donne pas la liste des appareils à cette app. Entre le nom et l'adresse MAC à la main."
                return
            } catch {
                // autre souci : on tente l'autorisation
            }
        }
        step = .authorize
    }

    // MARK: - Étape 2 : autorisation

    private var authorizeStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Autoriser l'app sur \(boxName ?? "la Freebox")", systemImage: "lock.shield.fill")
                .font(.headline)
                .symbolEffect(.pulse, isActive: busy)

            VStack(alignment: .leading, spacing: 8) {
                Text("1. Sois chez toi, à côté du Freebox Server.")
                Text("2. Appuie sur « Demander l'autorisation », puis valide sur l'écran du Freebox Server (flèche droite puis OK).")
                Text("3. Ensuite, dans Freebox OS › Gestion des accès › Applications, coche « Modification des réglages de la Freebox » pour « Réveil PC » : c'est ce qui permet d'allumer le PC.")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)

            Button {
                Task { await authorize() }
            } label: {
                HStack {
                    if busy { ProgressView() }
                    Text(busy ? "En attente de validation…" : "Demander l'autorisation")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .glassButton(prominent: true)
            .tint(.blue)
            .disabled(busy)

            Button("Modifier l'adresse") { step = .freebox }
                .font(.footnote)
                .frame(maxWidth: .infinity)
                .disabled(busy)
        }
        .padding(18)
        .glassPanel(cornerRadius: 26)
    }

    private func authorize() async {
        guard let client else { step = .freebox; return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await client.authorize()
        } catch {
            self.error = error.localizedDescription
            return
        }
        await loadHosts()
        step = .pc
    }

    private func loadHosts() async {
        guard let client else { return }
        do {
            hosts = try await client.lanHosts()
            hostsError = hosts.contains { $0.mac != nil } ? nil
                : "Aucun appareil trouvé sur la Freebox. Entre le nom et l'adresse MAC à la main."
        } catch {
            hostsError = "Liste des appareils indisponible (\(error.localizedDescription)). Entre le nom et l'adresse MAC à la main."
        }
    }

    // MARK: - Étape 3 : choix du PC

    private var sortedHosts: [LanHost] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return hosts
            .filter { $0.mac != nil }
            .filter { host in
                guard !query.isEmpty else { return true }
                return host.displayName.lowercased().contains(query)
                    || (host.mac ?? "").lowercased().contains(query)
                    || (host.vendorName ?? "").lowercased().contains(query)
            }
            .sorted { a, b in
                func rank(_ h: LanHost) -> Int {
                    (h.isEthernet ? 0 : 2) + (h.reachable == true ? 0 : 1)
                }
                if rank(a) != rank(b) { return rank(a) < rank(b) }
                return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
            }
    }

    private var normalizedMac: String? { MACAddress.normalize(pcMac) }

    private var canSave: Bool {
        client != nil && portNumber != nil
            && !pcName.trimmingCharacters(in: .whitespaces).isEmpty
            && normalizedMac != nil
    }

    private var pcStep: some View {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                Label("Choisis ton PC", systemImage: "desktopcomputer")
                    .font(.headline)
                Text("Le Wake-on-LAN marche surtout si le PC est branché en câble : les appareils en Ethernet sont en haut.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                if let hostsError {
                    Text(hostsError)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                } else if hosts.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Chargement des appareils…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .task { await loadHosts() }
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Rechercher", text: $search)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    .padding(10)
                    .glassPanel(cornerRadius: 14)

                    LazyVStack(spacing: 8) {
                        ForEach(sortedHosts) { device in
                            hostRow(device)
                        }
                    }
                }
            }
            .padding(18)
            .glassPanel(cornerRadius: 26)

            VStack(alignment: .leading, spacing: 10) {
                Label("Ou à la main", systemImage: "keyboard")
                    .font(.headline)
                TextField("Nom du PC", text: $pcName)
                    .autocorrectionDisabled()
                    .padding(12)
                    .glassPanel(cornerRadius: 14)
                TextField("Adresse MAC (AA:BB:CC:DD:EE:FF)", text: $pcMac)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                    .padding(12)
                    .glassPanel(cornerRadius: 14)
                if !pcMac.isEmpty && normalizedMac == nil {
                    Text("Adresse MAC invalide : 12 caractères hexadécimaux (0-9, A-F).")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Text("Sur le PC : invite de commandes › getmac /v, ligne de la carte Ethernet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(18)
            .glassPanel(cornerRadius: 26)

            Button {
                save()
            } label: {
                Label("Enregistrer", systemImage: "checkmark")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .glassButton(prominent: true)
            .tint(.green)
            .disabled(!canSave)
        }
    }

    private func hostRow(_ device: LanHost) -> some View {
        let selected = device.mac != nil && device.mac == normalizedMac
        return Button {
            pcName = device.displayName
            pcMac = device.mac ?? ""
        } label: {
            HStack(spacing: 12) {
                Image(systemName: device.isEthernet ? "cable.connector" : "wifi")
                    .frame(width: 24)
                    .foregroundStyle(device.reachable == true ? .green : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.displayName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text([device.mac, device.vendorName].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassPanel(cornerRadius: 16, tint: selected ? Color.green.opacity(0.18) : nil, interactive: true)
    }

    private func save() {
        guard let portNumber, let mac = normalizedMac else { return }
        let config = AppConfig(
            freeboxHost: cleanedHost,
            freeboxPort: portNumber,
            pcName: pcName.trimmingCharacters(in: .whitespaces),
            pcMac: mac
        )
        onDone(config)
    }
}
