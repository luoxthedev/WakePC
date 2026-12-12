import SwiftUI

/// Un « widget » de l'écran des perfs.
enum StatWidget: String, CaseIterable, Codable, Identifiable {
    case cpu, gpu, memory, network, disks, fans

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: return "Processeur"
        case .gpu: return "Carte graphique"
        case .memory: return "Mémoire"
        case .network: return "Réseau"
        case .disks: return "Disques"
        case .fans: return "Ventilateurs"
        }
    }

    var icon: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "display"
        case .memory: return "memorychip"
        case .network: return "network"
        case .disks: return "internaldrive"
        case .fans: return "fan"
        }
    }
}

/// Ordre et visibilité des widgets, gardés sur l'iPhone.
final class StatsLayout: ObservableObject {
    static let shared = StatsLayout()

    private struct Stored: Codable {
        var order: [String]
        var hidden: [String]
    }

    private static let key = "statsLayout"

    @Published private(set) var order: [StatWidget]
    @Published private(set) var hidden: Set<StatWidget>

    init() {
        var order: [StatWidget] = []
        var hidden: Set<StatWidget> = []
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            order = stored.order.compactMap { StatWidget(rawValue: $0) }
            hidden = Set(stored.hidden.compactMap { StatWidget(rawValue: $0) })
        }
        // Widgets ajoutés dans une future version : à la fin, visibles
        for widget in StatWidget.allCases where !order.contains(widget) {
            order.append(widget)
        }
        self.order = order
        self.hidden = hidden
    }

    var visibleWidgets: [StatWidget] { order.filter { !hidden.contains($0) } }

    func isHidden(_ widget: StatWidget) -> Bool { hidden.contains(widget) }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        order.move(fromOffsets: source, toOffset: destination)
        save()
    }

    func toggle(_ widget: StatWidget) {
        if hidden.contains(widget) { hidden.remove(widget) } else { hidden.insert(widget) }
        save()
    }

    func hide(_ widget: StatWidget) {
        hidden.insert(widget)
        save()
    }

    func reset() {
        order = StatWidget.allCases
        hidden = []
        save()
    }

    private func save() {
        let stored = Stored(order: order.map(\.rawValue), hidden: hidden.map(\.rawValue))
        if let data = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}

/// Feuille « Personnaliser » : glisser pour réorganiser, œil pour masquer.
struct StatsLayoutEditor: View {
    @ObservedObject var layout: StatsLayout
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(layout.order) { widget in
                        HStack(spacing: 12) {
                            Image(systemName: widget.icon)
                                .frame(width: 24)
                                .foregroundStyle(layout.isHidden(widget) ? Color.secondary : Color.accentColor)
                            Text(widget.title)
                                .foregroundStyle(layout.isHidden(widget) ? .secondary : .primary)
                            Spacer()
                            Button {
                                withAnimation { layout.toggle(widget) }
                            } label: {
                                Image(systemName: layout.isHidden(widget) ? "eye.slash" : "eye")
                                    .foregroundStyle(layout.isHidden(widget) ? Color.secondary : Color.accentColor)
                                    .frame(width: 32, height: 32)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(layout.isHidden(widget) ? "Afficher \(widget.title)" : "Masquer \(widget.title)")
                        }
                    }
                    .onMove { source, destination in
                        withAnimation { layout.move(fromOffsets: source, toOffset: destination) }
                    }
                } footer: {
                    Text("Fais glisser pour changer l'ordre. Touche l'œil pour afficher ou masquer un widget.")
                }

                Section {
                    Button("Réinitialiser", role: .destructive) {
                        withAnimation { layout.reset() }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Personnaliser")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
