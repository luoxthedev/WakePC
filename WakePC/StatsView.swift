import SwiftUI
import Charts

/// Écran des perfs du PC (CPU, GPU, RAM, réseau, disques, ventilos).
struct StatsView: View {
    let stats: PCStats
    let cpuHistory: [Double]
    let gpuHistory: [Double]

    @ObservedObject private var layout = StatsLayout.shared
    @State private var showEditor = false

    init(stats: PCStats, cpuHistory: [Double], gpuHistory: [Double]) {
        self.stats = stats
        self.cpuHistory = cpuHistory
        self.gpuHistory = gpuHistory
    }

    private enum Row: Identifiable {
        case single(StatWidget)
        case pair(StatWidget, StatWidget)

        var id: String {
            switch self {
            case .single(let w): return w.rawValue
            case .pair(let a, let b): return a.rawValue + "+" + b.rawValue
            }
        }
    }

    /// Widgets visibles qui ont quelque chose à afficher.
    private var renderable: [StatWidget] {
        layout.visibleWidgets.filter { widget in
            switch widget {
            case .cpu: return stats.cpu != nil
            case .gpu: return !stats.gpus.isEmpty
            case .memory: return stats.memory != nil
            case .network: return true
            case .disks: return !stats.drives.isEmpty || !stats.storage.isEmpty
            case .fans: return !stats.fans.isEmpty
            }
        }
    }

    /// Mémoire et réseau côte à côte quand ils se suivent.
    private var rows: [Row] {
        let list = renderable
        var result: [Row] = []
        var i = 0
        while i < list.count {
            let current = list[i]
            if i + 1 < list.count {
                let next = list[i + 1]
                let pair: Set<StatWidget> = [current, next]
                if pair == [.memory, .network] {
                    result.append(.pair(current, next))
                    i += 2
                    continue
                }
            }
            result.append(.single(current))
            i += 1
        }
        return result
    }

    var body: some View {
        VStack(spacing: 14) {
            ForEach(rows) { row in
                switch row {
                case .single(let widget):
                    widgetView(widget)
                case .pair(let a, let b):
                    HStack(alignment: .top, spacing: 14) {
                        widgetView(a)
                        widgetView(b)
                    }
                }
            }

            if renderable.isEmpty {
                Text("Tous les widgets sont masqués.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }

            if !stats.sensorsDriver {
                Label("Température CPU indisponible : installe le pilote PawnIO (install.bat le fait) puis redémarre le PC.",
                      systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                showEditor = true
            } label: {
                Label("Personnaliser", systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 4)
            }
            .glassButton()
            .padding(.top, 4)
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: layout.order)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: layout.hidden)
        .sheet(isPresented: $showEditor) {
            StatsLayoutEditor(layout: layout)
        }
    }

    @ViewBuilder
    private func widgetView(_ widget: StatWidget) -> some View {
        Group {
            switch widget {
            case .cpu:
                if let cpu = stats.cpu { cpuCard(cpu) }
            case .gpu:
                VStack(spacing: 14) {
                    ForEach(Array(stats.gpus.enumerated()), id: \.offset) { index, gpu in
                        gpuCard(gpu, history: index == 0 ? gpuHistory : [])
                    }
                }
            case .memory:
                if let memory = stats.memory { memoryCard(memory) }
            case .network:
                networkCard(stats.network)
            case .disks:
                disksCard
            case .fans:
                fansCard
            }
        }
        .contextMenu {
            Button {
                layout.hide(widget)
            } label: {
                Label("Masquer ce widget", systemImage: "eye.slash")
            }
            Button {
                showEditor = true
            } label: {
                Label("Personnaliser…", systemImage: "slider.horizontal.3")
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    // MARK: - Processeur

    private func cpuCard(_ cpu: PCStats.CPU) -> some View {
        Card(title: "Processeur", subtitle: cpu.name, icon: "cpu") {
            HStack(spacing: 18) {
                LoadRing(value: cpu.load, tint: .blue)
                VStack(alignment: .leading, spacing: 8) {
                    Metric(icon: "thermometer.medium", label: "Temp.", value: temp(cpu.temperature), color: tempColor(cpu.temperature))
                    Metric(icon: "speedometer", label: "Fréq.", value: ghz(cpu.clockMHz))
                    Metric(icon: "bolt", label: "Conso", value: watts(cpu.powerW))
                }
                Spacer(minLength: 0)
            }
            if cpuHistory.count > 1 { Sparkline(values: cpuHistory, tint: .blue) }
            if !cpu.coreLoads.isEmpty { CoreBars(loads: cpu.coreLoads) }
        }
    }

    // MARK: - Carte graphique

    private func gpuCard(_ gpu: PCStats.GPU, history: [Double]) -> some View {
        Card(title: "Carte graphique", subtitle: gpu.name, icon: "display") {
            HStack(spacing: 18) {
                LoadRing(value: gpu.load, tint: .purple)
                VStack(alignment: .leading, spacing: 8) {
                    Metric(icon: "thermometer.medium", label: "Temp.", value: temp(gpu.temperature), color: tempColor(gpu.temperature))
                    if gpu.hotSpot != nil {
                        Metric(icon: "flame", label: "Point chaud", value: temp(gpu.hotSpot), color: tempColor(gpu.hotSpot))
                    }
                    Metric(icon: "bolt", label: "Conso", value: watts(gpu.powerW))
                    Metric(icon: "speedometer", label: "Fréq.", value: ghz(gpu.clockMHz))
                    if let rpm = gpu.fanRpm {
                        Metric(icon: "fan", label: "Ventilo", value: "\(Int(rpm)) tr/min")
                    } else if let pct = gpu.fanPercent {
                        Metric(icon: "fan", label: "Ventilo", value: "\(Int(pct)) %")
                    }
                }
                Spacer(minLength: 0)
            }
            if let used = gpu.memoryUsedMB, let total = gpu.memoryTotalMB, total > 0 {
                BarRow(label: "Mémoire vidéo",
                       detail: String(format: "%.1f / %.1f Go", used / 1024, total / 1024),
                       fraction: used / total, tint: .purple)
            }
            if history.count > 1 { Sparkline(values: history, tint: .purple) }
        }
    }

    // MARK: - RAM et réseau

    private func memoryCard(_ memory: PCStats.Memory) -> some View {
        Card(title: "Mémoire", subtitle: nil, icon: "memorychip") {
            Text(String(format: "%.1f Go", memory.usedGB))
                .font(.system(.title2, design: .rounded).weight(.semibold).monospacedDigit())
                .contentTransition(.numericText(value: memory.usedGB))
                .animation(.snappy, value: memory.usedGB)
            Text(String(format: "sur %.0f Go", memory.totalGB))
                .font(.caption).foregroundStyle(.secondary)
            ProgressView(value: min(memory.load / 100, 1))
                .tint(memory.load > 85 ? .orange : .green)
        }
    }

    private func networkCard(_ net: PCStats.Network) -> some View {
        Card(title: "Réseau", subtitle: nil, icon: "network") {
            VStack(alignment: .leading, spacing: 6) {
                Label(rate(net.downBytesPerSec), systemImage: "arrow.down")
                    .foregroundStyle(.cyan)
                Label(rate(net.upBytesPerSec), systemImage: "arrow.up")
                    .foregroundStyle(.mint)
            }
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .contentTransition(.numericText())
            .animation(.snappy, value: net.downBytesPerSec)
        }
    }

    // MARK: - Disques et ventilos

    private var disksCard: some View {
        Card(title: "Disques", subtitle: nil, icon: "internaldrive") {
            ForEach(stats.drives) { drive in
                BarRow(label: drive.label.map { "\(drive.name) \($0)" } ?? drive.name,
                       detail: String(format: "%.0f Go libres sur %.0f", drive.freeGB, drive.totalGB),
                       fraction: drive.usedFraction,
                       tint: drive.usedFraction > 0.9 ? .orange : .teal)
            }
            let temps = stats.storage.filter { $0.temperature != nil }
            if !temps.isEmpty {
                Divider().overlay(Color.white.opacity(0.1))
                ForEach(temps) { disk in
                    HStack {
                        Text(disk.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Text(temp(disk.temperature)).font(.caption.monospacedDigit())
                            .foregroundStyle(tempColor(disk.temperature))
                    }
                }
            }
        }
    }

    private var fansCard: some View {
        Card(title: "Ventilateurs", subtitle: nil, icon: "fan") {
            ForEach(stats.fans) { fan in
                HStack {
                    Text(fan.name).font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int(fan.rpm)) tr/min")
                        .font(.subheadline.monospacedDigit())
                        .contentTransition(.numericText(value: fan.rpm))
                        .animation(.snappy, value: fan.rpm)
                }
            }
        }
    }

    // MARK: - Mise en forme

    private func temp(_ v: Double?) -> String { v.map { "\(Int($0.rounded())) °C" } ?? "—" }
    private func watts(_ v: Double?) -> String { v.map { "\(Int($0.rounded())) W" } ?? "—" }
    private func ghz(_ v: Double?) -> String { v.map { String(format: "%.2f GHz", $0 / 1000) } ?? "—" }

    private func tempColor(_ v: Double?) -> Color {
        guard let v else { return .secondary }
        if v >= 85 { return .red }
        if v >= 70 { return .orange }
        return .green
    }

    private func rate(_ bytesPerSec: Double) -> String {
        let bits = bytesPerSec * 8
        if bits >= 1_000_000_000 { return String(format: "%.2f Gb/s", bits / 1e9) }
        if bits >= 1_000_000 { return String(format: "%.1f Mb/s", bits / 1e6) }
        if bits >= 1_000 { return String(format: "%.0f kb/s", bits / 1e3) }
        return "0 kb/s"
    }
}

// MARK: - Petits composants

private struct Card<Content: View>: View {
    let title: String
    let subtitle: String?
    let icon: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.08), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.headline)
                    if let subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(cornerRadius: 22)
    }
}

private struct LoadRing: View {
    let value: Double?
    let tint: Color

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.10), lineWidth: 10)
            Circle()
                .trim(from: 0, to: min((value ?? 0) / 100, 1))
                .stroke(tint, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.4), value: value)
            VStack(spacing: 0) {
                Text(value.map { "\(Int($0.rounded()))" } ?? "—")
                    .font(.system(.title, design: .rounded).weight(.bold).monospacedDigit())
                    .contentTransition(.numericText(value: value ?? 0))
                    .animation(.snappy, value: value)
                Text("%").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 96, height: 96)
    }
}

private struct Metric: View {
    let icon: String
    let label: String
    let value: String
    var color: Color = .primary

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).frame(width: 18).foregroundStyle(.secondary)
            Text(label).foregroundStyle(.secondary)
            Text(value)
                .foregroundStyle(color)
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(.snappy, value: value)
        }
        .font(.subheadline)
    }
}

private struct BarRow: View {
    let label: String
    let detail: String
    let fraction: Double
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.subheadline)
                Spacer()
                Text(detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            ProgressView(value: min(max(fraction, 0), 1))
                .tint(tint)
                .animation(.smooth, value: fraction)
        }
    }
}

private struct Sparkline: View {
    let values: [Double]
    let tint: Color

    var body: some View {
        Chart(Array(values.enumerated()), id: \.offset) { point in
            AreaMark(x: .value("t", point.offset), y: .value("%", point.element))
                .foregroundStyle(tint.opacity(0.18))
                .interpolationMethod(.monotone)
            LineMark(x: .value("t", point.offset), y: .value("%", point.element))
                .foregroundStyle(tint)
                .interpolationMethod(.monotone)
        }
        .chartYScale(domain: 0...100)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: 44)
    }
}

private struct CoreBars: View {
    let loads: [Double]

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(Array(loads.enumerated()), id: \.offset) { _, load in
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.blue.opacity(0.35 + 0.65 * min(load / 100, 1)))
                    .frame(height: max(3, 28 * min(load / 100, 1)))
                    .frame(maxWidth: .infinity, maxHeight: 28, alignment: .bottom)
            }
        }
        .frame(height: 28)
        .accessibilityLabel("Charge par cœur")
    }
}
