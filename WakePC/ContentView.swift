import SwiftUI

struct ContentView: View {
    @StateObject private var vm = PCViewModel()
    @StateObject private var updates = UpdateChecker()
    @State private var showSettings = false
    @State private var pendingAction: PowerAction?
    @Environment(\.scenePhase) private var scenePhase

    /// Quand le PC est allumé et que l'agent répond, on affiche les perfs.
    private var showStats: Bool { vm.authorized && vm.state == .online && vm.stats != nil }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    header
                    if !vm.authorized {
                        Spacer(minLength: 40)
                        authorizeSection
                        Spacer(minLength: 40)
                    } else if showStats, let stats = vm.stats {
                        VStack(spacing: 14) {
                            statusCard(stats)
                            powerControls
                            StatsView(stats: stats, cpuHistory: vm.cpuHistory, gpuHistory: vm.gpuHistory)
                        }
                        .padding(.top, 20)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                        Spacer(minLength: 20)
                    } else {
                        Spacer(minLength: 40)
                        powerSection
                            .transition(.opacity.combined(with: .scale(scale: 0.92)))
                        if vm.state == .online {
                            agentSection
                                .padding(.top, 28)
                        }
                        Spacer(minLength: 40)
                    }
                    footer
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(minHeight: geo.size.height)
            }
            .scrollIndicators(.hidden)
        }
        .safeAreaInset(edge: .top, spacing: 0) { UpdateBanner(checker: updates) }
        .animation(.smooth(duration: 0.4), value: updates.available)
        .background { Backdrop(state: vm.state).ignoresSafeArea() }
        .overlay(alignment: .bottom) { toastView }
        .preferredColorScheme(.dark)
        .animation(.smooth(duration: 0.45), value: vm.state)
        .animation(.smooth(duration: 0.45), value: showStats)
        .animation(.spring(duration: 0.4), value: vm.toast)
        .sensoryFeedback(.success, trigger: vm.successTick)
        .fullScreenCover(isPresented: $vm.showSetup) {
            SetupView(initial: vm.config, canCancel: vm.config?.isComplete == true) { config in
                vm.applyConfig(config)
                Task { await vm.refresh() }
            }
            .interactiveDismissDisabled(vm.config?.isComplete != true)
        }
        .sheet(isPresented: $showSettings) {
            AgentSettingsView(settings: vm.agentSettings) { vm.saveAgentSettings($0) }
        }
        .confirmationDialog(
            pendingAction?.question ?? "",
            isPresented: Binding(
                get: { pendingAction != nil },
                set: { if !$0 { pendingAction = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingAction
        ) { action in
            Button(action.title, role: .destructive) {
                Task { await vm.power(action) }
            }
            Button("Annuler", role: .cancel) {}
        } message: { action in
            Text(action.warning)
        }
        .task {
            // État via la Freebox toutes les 5 secondes
            while !Task.isCancelled {
                await vm.refresh()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
        .task {
            // Perfs du PC toutes les 2 secondes
            while !Task.isCancelled {
                await vm.refreshStats()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        .task { await updates.check() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await updates.check()
                    await vm.refresh()
                    await vm.refreshStats()
                }
            } else if phase == .background {
                updates.appWentToBackground()
            }
        }
        .onOpenURL { _ in
            Task { await vm.refreshStats() }
        }
    }

    // MARK: - En-tête

    private var header: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Circle()
                    .fill(stateColor)
                    .frame(width: 9, height: 9)
                    .shadow(color: stateColor.opacity(0.8), radius: 4)
                VStack(alignment: .leading, spacing: 1) {
                    Text(vm.pcName)
                        .font(.system(.headline, design: .rounded).weight(.bold))
                    Text("via \(vm.freeboxHost)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassPanel(cornerRadius: 30)

            Spacer()

            Menu {
                    Button {
                        showSettings = true
                    } label: {
                        Label("Réglages des perfs", systemImage: "chart.xyaxis.line")
                    }
                    Button {
                        vm.showSetup = true
                    } label: {
                        Label("Changer de PC / de Freebox", systemImage: "arrow.triangle.2.circlepath")
                    }
                    Button(role: .destructive) {
                        vm.forget()
                    } label: {
                        Label("Réinitialiser l'autorisation", systemImage: "key.slash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 46, height: 46)
                        .contentShape(Circle())
                }
                .glassCircle(interactive: true)
        }
    }

    // MARK: - Bouton d'allumage

    private var pulsing: Bool {
        vm.state == .waking || vm.state == .stopping || vm.busy
    }

    private var powerSection: some View {
        VStack(spacing: 28) {
            Button {
                Task { await vm.wake() }
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 76, weight: .semibold))
                    .foregroundStyle(stateColor)
                    .symbolEffect(.pulse, isActive: pulsing)
                    .frame(width: 210, height: 210)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassCircle(tint: stateColor.opacity(0.22), interactive: true)
            .overlay {
                Circle()
                    .strokeBorder(stateColor.opacity(0.45), lineWidth: 2)
                    .allowsHitTesting(false)
            }
            .shadow(color: stateColor.opacity(0.35), radius: 36)
            .disabled(vm.busy || vm.state == .online || vm.state == .waking || vm.state == .stopping)

            VStack(spacing: 6) {
                Text(stateLabel)
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .contentTransition(.interpolate)
                Text(stateHint)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            // Envoie le signal même si l'app pense le PC allumé
            if vm.state != .offline {
                Button {
                    Task { await vm.wake() }
                } label: {
                    Label("Forcer l'allumage", systemImage: "bolt.fill")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 6)
                }
                .glassButton()
                .tint(.orange)
                .disabled(vm.busy)
            }
        }
    }

    // MARK: - Perfs : état compact + commandes

    private func statusCard(_ stats: PCStats) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "power")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.green)
                .frame(width: 52, height: 52)
                .background(Color.green.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text("Allumé")
                    .font(.system(.title3, design: .rounded).weight(.bold))
                Text("Depuis \(uptime(stats.uptimeSeconds))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            Spacer()
        }
        .padding(16)
        .glassPanel(cornerRadius: 26)
    }

    private var powerControls: some View {
        GlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                ForEach(PowerAction.allCases) { action in
                    Button {
                        pendingAction = action
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: action.icon)
                                .font(.title3.weight(.semibold))
                            Text(action.title)
                                .font(.caption.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(action == .shutdown ? Color.red : Color.primary)
                    .glassPanel(cornerRadius: 22,
                                tint: action == .shutdown ? Color.red.opacity(0.22) : nil,
                                interactive: true)
                }
            }
        }
        .disabled(!vm.canControlPower)
        .opacity(vm.canControlPower ? 1 : 0.5)
    }

    // MARK: - Agent PC pas encore joignable

    @ViewBuilder
    private var agentSection: some View {
        if !vm.agentSettings.isConfigured {
            Button {
                showSettings = true
            } label: {
                Label("Afficher les perfs du PC", systemImage: "chart.xyaxis.line")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 6)
            }
            .glassButton()
        } else if let message = vm.agentMessage {
            VStack(spacing: 12) {
                Label(message, systemImage: "network.slash")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button {
                    Tailscale.activateViaShortcut()
                } label: {
                    Label("Activer Tailscale", systemImage: "bolt.horizontal.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 6)
                }
                .glassButton(prominent: true)
                .tint(.blue)
            }
            .padding(16)
            .glassPanel(cornerRadius: 22)
        } else {
            HStack(spacing: 10) {
                ProgressView()
                Text("Connexion à l'agent du PC…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassPanel(cornerRadius: 30)
        }
    }

    // MARK: - Première autorisation

    private var authorizeSection: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 52))
                .foregroundStyle(.blue)
                .symbolEffect(.pulse, isActive: vm.busy)
            Text("Autoriser l'app sur la Freebox")
                .font(.system(.title3, design: .rounded).weight(.bold))
            Text("À faire une seule fois, connecté au Wi-Fi de la maison. Après avoir appuyé, valide la demande sur l'écran du Freebox Server.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                Task { await vm.authorize() }
            } label: {
                HStack {
                    if vm.busy { ProgressView() }
                    Text(vm.busy ? "En attente de validation…" : "Demander l'autorisation")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .glassButton(prominent: true)
            .tint(.blue)
            .disabled(vm.busy)
        }
        .padding(24)
        .glassPanel(cornerRadius: 30)
    }

    // MARK: - Pied de page et toast

    private var footer: some View {
        VStack(spacing: 8) {
            if let message = vm.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
            if let lastCheck = vm.lastCheck {
                Text("Vérifié \(lastCheck.formatted(date: .omitted, time: .standard))")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .contentTransition(.numericText())
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var toastView: some View {
        if let toast = vm.toast {
            Label(toast, systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .glassPanel(cornerRadius: 30)
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: - Textes et couleurs

    private var stateColor: Color {
        switch vm.state {
        case .online: return .green
        case .waking: return .orange
        case .stopping: return Color(red: 1.0, green: 0.42, blue: 0.25)
        case .offline: return .white
        case .unknown: return .gray
        }
    }

    private var stateLabel: String {
        switch vm.state {
        case .online: return "Allumé"
        case .waking: return "Démarrage…"
        case .stopping: return "Extinction…"
        case .offline: return "Éteint"
        case .unknown: return "Recherche…"
        }
    }

    private var stateHint: String {
        switch vm.state {
        case .online: return "Ton PC est en ligne."
        case .waking: return "Signal envoyé, le PC démarre."
        case .stopping: return "Le PC s'arrête. La Freebox peut mettre une minute à le voir éteint."
        case .offline:
            if let seen = vm.lastSeen {
                return "Vu pour la dernière fois \(seen.formatted(.relative(presentation: .named))).\nAppuie sur le bouton pour l'allumer."
            }
            return "Appuie sur le bouton pour l'allumer."
        case .unknown: return "Connexion à la Freebox…"
        }
    }

    private func uptime(_ seconds: Double) -> String {
        let total = Int(seconds)
        let days = total / 86_400, hours = (total % 86_400) / 3600, minutes = (total % 3600) / 60
        if days > 0 { return "\(days) j \(hours) h" }
        if hours > 0 { return "\(hours) h \(minutes) min" }
        return "\(minutes) min"
    }
}

#Preview {
    ContentView()
}
