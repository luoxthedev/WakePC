import SwiftUI

/// Réglages de l'agent PC : adresse Tailscale, port, code d'accès.
struct AgentSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AgentSettings
    @State private var testing = false
    @State private var testResult: String?
    @State private var testOK = false
    let onSave: (AgentSettings) -> Void

    init(settings: AgentSettings, onSave: @escaping (AgentSettings) -> Void) {
        _draft = State(initialValue: settings)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("100.x.x.x ou mon-pc.xxx.ts.net", text: $draft.host)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Port", value: $draft.port, format: .number.grouping(.never))
                        .keyboardType(.numberPad)
                } header: {
                    Text("Adresse Tailscale du PC")
                } footer: {
                    Text("Affichée à la fin de install.bat, ou dans l'app Tailscale (ligne de ton PC).\n\nAstuce : mets plutôt le nom MagicDNS du PC (ex. mon-pc.tailxxxx.ts.net, dans l'app Tailscale > ton PC) et active « VPN On Demand » dans Tailscale (photo de profil > VPN On Demand). Tailscale s'allumera tout seul quand l'app en a besoin.")
                }

                Section {
                    TextField("XXXX-XXXX-XXXX", text: $draft.token)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                } header: {
                    Text("Code d'accès")
                } footer: {
                    Text("Aussi affiché à la fin de install.bat.")
                }

                Section {
                    Button {
                        Task { await test() }
                    } label: {
                        HStack {
                            Text("Tester la connexion")
                            Spacer()
                            if testing { ProgressView() }
                        }
                    }
                    .disabled(testing || !draft.isConfigured)
                    if let testResult {
                        Label(testResult, systemImage: testOK ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(testOK ? .green : .orange)
                            .font(.subheadline)
                    }
                } footer: {
                    Text("Tailscale doit être activé sur l'iPhone.")
                }

                Section {
                    Button {
                        Tailscale.activateViaShortcut()
                    } label: {
                        Label("Tester le raccourci", systemImage: "bolt.horizontal.circle")
                    }
                } header: {
                    Text("Tailscale")
                } footer: {
                    Text("Solution de secours si VPN On Demand ne suffit pas : dans l'app Raccourcis, crée un raccourci nommé « \(Tailscale.shortcutName) » contenant l'action Tailscale « Connect ». L'app pourra alors allumer Tailscale d'un appui.")
                }
            }
            .navigationTitle("Perfs du PC")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        onSave(cleaned)
                        dismiss()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var cleaned: AgentSettings {
        AgentSettings(host: draft.host.trimmingCharacters(in: .whitespaces),
                      port: draft.port,
                      token: draft.token.trimmingCharacters(in: .whitespaces).uppercased())
    }

    private func test() async {
        testing = true
        defer { testing = false }
        do {
            let stats = try await AgentClient(settings: cleaned).stats()
            testOK = true
            testResult = "Connecté à \(stats.hostname)"
        } catch {
            testOK = false
            testResult = error.localizedDescription
        }
    }
}
