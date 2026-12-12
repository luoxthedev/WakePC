using System.Net;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using LibreHardwareMonitor.Hardware;

namespace WakePCAgent;

/// <summary>
/// Agent WakePC : donne les perfs du PC (CPU, GPU, RAM, disques, réseau…) à l'app iPhone
/// via Tailscale. Tourne en arrière-plan avec une icône près de l'horloge et se met à jour tout seul.
/// </summary>
public static class Program
{
    public static readonly string Version = ReadVersion();

    public static readonly string DataDir = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "WakePCAgent");

    public static readonly JsonSerializerOptions Json = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = JsonIgnoreCondition.Never,
        NumberHandling = JsonNumberHandling.AllowNamedFloatingPointLiterals,
    };

    /// <summary>Arguments à redonner à la nouvelle version après une mise à jour.</summary>
    public static readonly List<string> RestartArgs = new();

    [STAThread]
    public static int Main(string[] args)
    {
        string configPath = Path.Combine(DataDir, "config.json");
        bool noTray = args.Contains("--no-tray");
        string? updatedFrom = null;
        int waitPid = 0;
        for (int i = 0; i < args.Length - 1; i++)
        {
            if (args[i] == "--config") configPath = args[i + 1];
            if (args[i] == "--updated-from") updatedFrom = args[i + 1];
            if (args[i] == "--wait-pid") int.TryParse(args[i + 1], out waitPid);
        }

        if (args.Contains("--config")) { RestartArgs.Add("--config"); RestartArgs.Add(configPath); }
        if (noTray) RestartArgs.Add("--no-tray");

        AppDomain.CurrentDomain.UnhandledException += (_, e) => Log.Write($"Erreur fatale : {e.ExceptionObject}");

        // Après une mise à jour : on attend que l'ancienne version soit bien fermée
        if (waitPid > 0)
        {
            try { System.Diagnostics.Process.GetProcessById(waitPid).WaitForExit(15000); } catch { }
        }
        Updater.CleanupOldFiles();

        using var mutex = new Mutex(true, @"Global\WakePCAgent", out bool firstInstance);
        if (!firstInstance)
        {
            bool acquired;
            try { acquired = mutex.WaitOne(TimeSpan.FromSeconds(10)); }
            catch (AbandonedMutexException) { acquired = true; } // l'ancienne copie s'est fermée brutalement
            if (!acquired)
            {
                Log.Write("L'agent tourne déjà : arrêt de cette copie.");
                return 0;
            }
        }

        AgentConfig config;
        try
        {
            config = JsonSerializer.Deserialize<AgentConfig>(File.ReadAllText(configPath), Json)
                     ?? throw new InvalidDataException("config vide");
            if (string.IsNullOrWhiteSpace(config.Token) || config.Token.Length < 8)
                throw new InvalidDataException("code d'accès manquant ou trop court");
        }
        catch (Exception ex)
        {
            Log.Write($"Impossible de lire {configPath} : {ex.Message}");
            if (!noTray)
                MessageBox.Show($"Configuration introuvable ou invalide.\nRelance install.bat.\n\n{ex.Message}",
                    "WakePC Agent", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }

        if (args.Contains("--update-now"))
        {
            // Mise à jour immédiate (tests / dépannage), sans démarrer le serveur
            var u = new Updater(config.GithubToken);
            try
            {
                var info = u.CheckAsync().GetAwaiter().GetResult();
                if (info == null) { Log.Write($"Déjà à jour ({Version})."); return 0; }
                u.InstallAsync(info).GetAwaiter().GetResult();
                try { mutex.ReleaseMutex(); } catch { }
                return 0;
            }
            catch (Exception ex)
            {
                Log.Write($"Mise à jour impossible : {ex.Message}");
                return 2;
            }
        }

        Log.Write($"Démarrage de l'agent {Version} sur le port {config.Port}");

        using var sampler = new Sampler();
        sampler.Start();

        using var server = new Server(config, sampler);
        var serverThread = new Thread(server.Run) { IsBackground = true, Name = "Server" };
        serverThread.Start();

        var updater = new Updater(config.GithubToken);

        if (noTray)
        {
            // Mode sans icône (tests) : tourne jusqu'à ce qu'on tue le processus
            Thread.Sleep(Timeout.Infinite);
            return 0;
        }

        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        using var tray = new TrayContext(config, sampler, updater, updatedFrom);
        Application.Run(tray);

        Log.Write("Agent arrêté.");
        server.Dispose();   // libère le port tout de suite
        sampler.Dispose();
        try { mutex.ReleaseMutex(); } catch { }
        return 0;
    }

    private static string ReadVersion()
    {
        var info = typeof(Program).Assembly
            .GetCustomAttributes(typeof(System.Reflection.AssemblyInformationalVersionAttribute), false)
            .OfType<System.Reflection.AssemblyInformationalVersionAttribute>()
            .FirstOrDefault()?.InformationalVersion ?? "0.0.0";
        var plus = info.IndexOf('+');
        return plus >= 0 ? info[..plus] : info;
    }
}

public sealed class AgentConfig
{
    public int Port { get; set; } = 47115;
    public string Token { get; set; } = "";
    /// <summary>Clé GitHub en lecture seule (repo WakePC) pour les mises à jour. Optionnelle.</summary>
    public string? GithubToken { get; set; }
}

// ---------------------------------------------------------------------------
// Serveur HTTP
// ---------------------------------------------------------------------------

public sealed class Server : IDisposable
{
    private readonly HttpListener _listener = new();
    private readonly byte[] _token;
    private readonly Sampler _sampler;

    public Server(AgentConfig config, Sampler sampler)
    {
        _sampler = sampler;
        _token = Encoding.UTF8.GetBytes(config.Token.Trim());
        _listener.Prefixes.Add($"http://+:{config.Port}/");
    }

    public void Run()
    {
        // Le port peut être encore pris quelques secondes (ex. juste après une mise à jour)
        for (int attempt = 1; ; attempt++)
        {
            try { _listener.Start(); break; }
            catch (HttpListenerException ex) when (attempt < 30)
            {
                Log.Write($"Port occupé ({ex.Message}), nouvel essai dans 2 s…");
                Thread.Sleep(2000);
            }
        }
        while (_listener.IsListening)
        {
            HttpListenerContext ctx;
            try { ctx = _listener.GetContext(); }
            catch (HttpListenerException) { break; }
            catch (ObjectDisposedException) { break; }
            _ = Task.Run(() => Handle(ctx));
        }
    }

    private void Handle(HttpListenerContext ctx)
    {
        try
        {
            var path = ctx.Request.Url?.AbsolutePath.TrimEnd('/') ?? "";

            if (!Authorized(ctx.Request))
            {
                Reply(ctx, 401, new { error = "unauthorized" });
                return;
            }

            switch (path)
            {
                case "/api/health":
                    Reply(ctx, 200, new { ok = true, version = Program.Version, hostname = Environment.MachineName });
                    break;
                case "/api/stats":
                    ReplyRaw(ctx, 200, _sampler.LatestJson);
                    break;
                case "/api/power":
                    if (ctx.Request.HttpMethod != "POST") { Reply(ctx, 405, new { error = "method_not_allowed" }); break; }
                    var action = ctx.Request.QueryString["action"] ?? "";
                    if (!Power.IsValid(action)) { Reply(ctx, 400, new { error = "bad_action" }); break; }
                    Log.Write($"Commande reçue depuis l'iPhone : {action} ({ctx.Request.RemoteEndPoint?.Address})");
                    Reply(ctx, 202, new { ok = true, action });
                    Power.RunSoon(action); // après la réponse, pour que l'iPhone reçoive la confirmation
                    break;
                default:
                    Reply(ctx, 404, new { error = "not_found" });
                    break;
            }
        }
        catch (Exception ex)
        {
            Log.Write($"Erreur requête : {ex.Message}");
            try { Reply(ctx, 500, new { error = "internal" }); } catch { /* client parti */ }
        }
    }

    private bool Authorized(HttpListenerRequest request)
    {
        var header = request.Headers["Authorization"] ?? "";
        const string prefix = "Bearer ";
        if (!header.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) return false;
        var given = Encoding.UTF8.GetBytes(header[prefix.Length..].Trim());
        return CryptographicOperations.FixedTimeEquals(given, _token);
    }

    private static void Reply(HttpListenerContext ctx, int status, object body) =>
        ReplyRaw(ctx, status, JsonSerializer.Serialize(body, Program.Json));

    private static void ReplyRaw(HttpListenerContext ctx, int status, string json)
    {
        var bytes = Encoding.UTF8.GetBytes(json);
        ctx.Response.StatusCode = status;
        ctx.Response.ContentType = "application/json; charset=utf-8";
        ctx.Response.Headers["Cache-Control"] = "no-store";
        ctx.Response.ContentLength64 = bytes.Length;
        ctx.Response.OutputStream.Write(bytes);
        ctx.Response.OutputStream.Close();
    }

    public void Dispose()
    {
        try { _listener.Stop(); _listener.Close(); } catch { }
    }
}

// ---------------------------------------------------------------------------
// Lecture des capteurs (toutes les 2 secondes, en arrière-plan)
// ---------------------------------------------------------------------------

public sealed class Sampler : IDisposable
{
    private readonly Computer _computer = new()
    {
        IsCpuEnabled = true,
        IsGpuEnabled = true,
        IsMotherboardEnabled = true,
        IsStorageEnabled = true,
    };

    private readonly UpdateVisitor _visitor = new();
    private readonly NetworkMeter _network = new();
    private readonly CancellationTokenSource _stop = new();
    private volatile string _latest = "{}";
    private volatile Snapshot? _latestSnapshot;

    public Snapshot? Latest => _latestSnapshot;
    private bool _opened;

    public string LatestJson => _latest;

    public void Start()
    {
        try
        {
            _computer.Open();
            _opened = true;
        }
        catch (Exception ex)
        {
            Log.Write($"Capteurs indisponibles : {ex.Message}");
        }

        Sample(); // première mesure tout de suite
        var thread = new Thread(Loop) { IsBackground = true, Name = "Sampler" };
        thread.Start();
    }

    private void Loop()
    {
        while (!_stop.IsCancellationRequested)
        {
            Thread.Sleep(2000);
            Sample();
        }
    }

    private void Sample()
    {
        try
        {
            if (_opened) _computer.Accept(_visitor);
            var snapshot = Build();
            _latestSnapshot = snapshot;
            _latest = JsonSerializer.Serialize(snapshot, Program.Json);
        }
        catch (Exception ex)
        {
            Log.Write($"Erreur de mesure : {ex.Message}");
        }
    }

    private Snapshot Build()
    {
        var hardware = _opened ? _computer.Hardware.ToList() : new List<IHardware>();

        // --- CPU ---
        CpuInfo? cpu = null;
        var cpuHw = hardware.FirstOrDefault(h => h.HardwareType == HardwareType.Cpu);
        if (cpuHw != null)
        {
            var s = AllSensors(cpuHw).ToList();
            var temps = s.Where(x => x.SensorType == SensorType.Temperature && Valid(x.Value) && x.Value > 0).ToList();
            var temp = temps.FirstOrDefault(x => x.Name.Contains("Tctl") || x.Name.Contains("Package"))
                       ?? temps.OrderByDescending(x => x.Value).FirstOrDefault();
            var clocks = s.Where(x => x.SensorType == SensorType.Clock && x.Name.StartsWith("Core #") && Valid(x.Value) && x.Value > 0)
                          .Select(x => (double)x.Value!.Value).ToList();
            var coreLoads = s.Where(x => x.SensorType == SensorType.Load && x.Name.StartsWith("CPU Core #") && Valid(x.Value))
                             .OrderBy(x => x.Index)
                             .Select(x => Round(x.Value) ?? 0)
                             .ToList();

            cpu = new CpuInfo(
                Name: cpuHw.Name.Trim(),
                Load: Round(Find(s, SensorType.Load, "CPU Total")?.Value),
                Temperature: Round(temp?.Value),
                ClockMHz: clocks.Count > 0 ? Math.Round(clocks.Average()) : null,
                PowerW: Positive(Find(s, SensorType.Power, "Package")?.Value ?? Find(s, SensorType.Power, "CPU Package")?.Value),
                CoreLoads: coreLoads);
        }

        // --- GPU(s) ---
        var gpus = new List<GpuInfo>();
        foreach (var h in hardware.Where(h => h.HardwareType is HardwareType.GpuNvidia or HardwareType.GpuAmd or HardwareType.GpuIntel))
        {
            var s = AllSensors(h).ToList();
            var load = Find(s, SensorType.Load, "GPU Core") ?? Find(s, SensorType.Load, "D3D 3D");
            var memUsed = Find(s, SensorType.SmallData, "GPU Memory Used") ?? Find(s, SensorType.SmallData, "D3D Dedicated Memory Used");
            var memTotal = Find(s, SensorType.SmallData, "GPU Memory Total") ?? Find(s, SensorType.SmallData, "D3D Dedicated Memory Total");
            var power = Find(s, SensorType.Power, "GPU Package") ?? Find(s, SensorType.Power, "GPU Power")
                        ?? s.FirstOrDefault(x => x.SensorType == SensorType.Power && Valid(x.Value));
            var fan = s.FirstOrDefault(x => x.SensorType == SensorType.Fan && Valid(x.Value));
            var fanPct = s.FirstOrDefault(x => x.SensorType == SensorType.Control && Valid(x.Value));

            gpus.Add(new GpuInfo(
                Name: h.Name.Trim(),
                Load: Round(load?.Value),
                Temperature: Positive(Find(s, SensorType.Temperature, "GPU Core")?.Value),
                HotSpot: Positive(Find(s, SensorType.Temperature, "GPU Hot Spot")?.Value),
                ClockMHz: Round(Find(s, SensorType.Clock, "GPU Core")?.Value),
                MemoryUsedMB: Round(memUsed?.Value),
                MemoryTotalMB: Round(memTotal?.Value),
                PowerW: Round(power?.Value),
                FanRpm: Round(fan?.Value),
                FanPercent: Round(fanPct?.Value)));
        }

        // --- Ventilateurs de la carte mère (demande le pilote PawnIO) ---
        var fans = new List<FanInfo>();
        foreach (var h in hardware.Where(h => h.HardwareType == HardwareType.Motherboard))
            foreach (var x in AllSensors(h).Where(x => x.SensorType == SensorType.Fan && Valid(x.Value) && x.Value > 0))
                fans.Add(new FanInfo(x.Name, Math.Round(x.Value!.Value)));

        // --- Températures des disques ---
        var storage = new List<StorageInfo>();
        foreach (var h in hardware.Where(h => h.HardwareType == HardwareType.Storage))
        {
            var t = AllSensors(h).FirstOrDefault(x => x.SensorType == SensorType.Temperature && Valid(x.Value) && x.Value > 0);
            storage.Add(new StorageInfo(h.Name.Trim(), Round(t?.Value)));
        }

        // --- Espace disque (lettres de lecteur) ---
        var drives = new List<DriveSpace>();
        foreach (var d in DriveInfo.GetDrives())
        {
            try
            {
                if (!d.IsReady || d.DriveType != DriveType.Fixed) continue;
                drives.Add(new DriveSpace(
                    d.Name.TrimEnd('\\'),
                    string.IsNullOrWhiteSpace(d.VolumeLabel) ? null : d.VolumeLabel,
                    Math.Round(d.TotalSize / 1e9, 1),
                    Math.Round(d.AvailableFreeSpace / 1e9, 1)));
            }
            catch { /* lecteur indisponible */ }
        }

        var (down, up) = _network.Measure();

        return new Snapshot(
            Version: Program.Version,
            Hostname: Environment.MachineName,
            Timestamp: DateTimeOffset.UtcNow,
            UptimeSeconds: Environment.TickCount64 / 1000,
            Cpu: cpu,
            Gpus: gpus,
            Memory: MemoryReader.Read(),
            Drives: drives,
            Storage: storage,
            Fans: fans,
            Network: new NetworkInfo(Math.Round(down), Math.Round(up)),
            SensorsDriver: cpu?.Temperature != null);
    }

    private static IEnumerable<ISensor> AllSensors(IHardware h) =>
        h.Sensors.Concat(h.SubHardware.SelectMany(AllSensors));

    private static ISensor? Find(IEnumerable<ISensor> sensors, SensorType type, string name) =>
        sensors.FirstOrDefault(x => x.SensorType == type && x.Name == name && Valid(x.Value));

    private static bool Valid(float? v) => v.HasValue && !float.IsNaN(v.Value) && !float.IsInfinity(v.Value);

    private static double? Round(float? v) => Valid(v) ? Math.Round(v!.Value, 1) : null;

    /// Sans pilote, certains capteurs renvoient 0 : on considère alors la valeur comme absente.
    private static double? Positive(float? v) => Valid(v) && v > 0 ? Math.Round(v!.Value, 1) : null;

    public void Dispose()
    {
        _stop.Cancel();
        try { if (_opened) _computer.Close(); } catch { }
    }
}

public sealed class UpdateVisitor : IVisitor
{
    public void VisitComputer(IComputer computer) => computer.Traverse(this);

    public void VisitHardware(IHardware hardware)
    {
        hardware.Update();
        foreach (var sub in hardware.SubHardware) sub.Accept(this);
    }

    public void VisitSensor(ISensor sensor) { }
    public void VisitParameter(IParameter parameter) { }
}

/// <summary>Débit réseau total (octets/s), Tailscale et interfaces virtuelles exclues.</summary>
public sealed class NetworkMeter
{
    private long _lastRx, _lastTx;
    private DateTime _lastTime = DateTime.MinValue;

    public (double down, double up) Measure()
    {
        long rx = 0, tx = 0;
        foreach (var nic in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (nic.OperationalStatus != OperationalStatus.Up) continue;
            if (nic.NetworkInterfaceType is NetworkInterfaceType.Loopback or NetworkInterfaceType.Tunnel) continue;
            var desc = nic.Description + " " + nic.Name;
            if (desc.Contains("Tailscale", StringComparison.OrdinalIgnoreCase) ||
                desc.Contains("Wintun", StringComparison.OrdinalIgnoreCase) ||
                desc.Contains("Bluetooth", StringComparison.OrdinalIgnoreCase) ||
                desc.Contains("Virtual", StringComparison.OrdinalIgnoreCase)) continue;
            try
            {
                var st = nic.GetIPStatistics();
                rx += st.BytesReceived;
                tx += st.BytesSent;
            }
            catch { }
        }

        var now = DateTime.UtcNow;
        double down = 0, up = 0;
        if (_lastTime != DateTime.MinValue)
        {
            var secs = (now - _lastTime).TotalSeconds;
            if (secs > 0.2)
            {
                down = Math.Max(0, (rx - _lastRx) / secs);
                up = Math.Max(0, (tx - _lastTx) / secs);
            }
        }
        _lastRx = rx; _lastTx = tx; _lastTime = now;
        return (down, up);
    }
}

/// <summary>Éteindre, redémarrer ou mettre en veille le PC.</summary>
public static class Power
{
    [DllImport("powrprof.dll", SetLastError = true)]
    private static extern bool SetSuspendState(bool hibernate, bool forceCritical, bool disableWakeEvent);

    public static bool IsValid(string action) => action is "shutdown" or "restart" or "sleep";

    public static void RunSoon(string action) => Task.Run(async () =>
    {
        await Task.Delay(1500);
        try
        {
            switch (action)
            {
                case "shutdown":
                    // /t 5 : 5 s de délai, les applis ouvertes sont fermées
                    System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("shutdown.exe", "/s /t 5 /c \"Extinction demandée depuis l'iPhone\"") { CreateNoWindow = true, UseShellExecute = false });
                    break;
                case "restart":
                    System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("shutdown.exe", "/r /t 5 /c \"Redémarrage demandé depuis l'iPhone\"") { CreateNoWindow = true, UseShellExecute = false });
                    break;
                case "sleep":
                    // false = veille (pas d'hibernation), réveil réseau autorisé
                    if (!SetSuspendState(false, false, false))
                        Log.Write($"Mise en veille refusée (code {Marshal.GetLastWin32Error()})");
                    break;
            }
        }
        catch (Exception ex)
        {
            Log.Write($"Commande {action} impossible : {ex.Message}");
        }
    });
}

public static class MemoryReader
{
    [StructLayout(LayoutKind.Sequential)]
    private struct MEMORYSTATUSEX
    {
        public uint dwLength;
        public uint dwMemoryLoad;
        public ulong ullTotalPhys;
        public ulong ullAvailPhys;
        public ulong ullTotalPageFile;
        public ulong ullAvailPageFile;
        public ulong ullTotalVirtual;
        public ulong ullAvailVirtual;
        public ulong ullAvailExtendedVirtual;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GlobalMemoryStatusEx(ref MEMORYSTATUSEX buffer);

    public static MemoryInfo? Read()
    {
        var m = new MEMORYSTATUSEX { dwLength = (uint)Marshal.SizeOf<MEMORYSTATUSEX>() };
        if (!GlobalMemoryStatusEx(ref m)) return null;
        const double gb = 1024.0 * 1024 * 1024;
        return new MemoryInfo(
            UsedGB: Math.Round((m.ullTotalPhys - m.ullAvailPhys) / gb, 1),
            TotalGB: Math.Round(m.ullTotalPhys / gb, 1),
            Load: m.dwMemoryLoad);
    }
}

public static class Log
{
    private static readonly object Gate = new();

    public static void Write(string message)
    {
        try
        {
            lock (Gate)
            {
                Directory.CreateDirectory(Program.DataDir);
                var path = Path.Combine(Program.DataDir, "agent.log");
                if (File.Exists(path) && new FileInfo(path).Length > 1_000_000)
                    File.Delete(path);
                File.AppendAllText(path, $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} {message}{Environment.NewLine}");
            }
        }
        catch { /* le journal ne doit jamais faire planter l'agent */ }
        Console.WriteLine(message);
    }
}

// ---------------------------------------------------------------------------
// Format JSON envoyé à l'app
// ---------------------------------------------------------------------------

public sealed record Snapshot(
    string Version,
    string Hostname,
    DateTimeOffset Timestamp,
    long UptimeSeconds,
    CpuInfo? Cpu,
    List<GpuInfo> Gpus,
    MemoryInfo? Memory,
    List<DriveSpace> Drives,
    List<StorageInfo> Storage,
    List<FanInfo> Fans,
    NetworkInfo Network,
    bool SensorsDriver);

public sealed record CpuInfo(string Name, double? Load, double? Temperature, double? ClockMHz, double? PowerW, List<double> CoreLoads);

public sealed record GpuInfo(string Name, double? Load, double? Temperature, double? HotSpot, double? ClockMHz,
    double? MemoryUsedMB, double? MemoryTotalMB, double? PowerW, double? FanRpm, double? FanPercent);

public sealed record MemoryInfo(double UsedGB, double TotalGB, double Load);

public sealed record DriveSpace(string Name, string? Label, double TotalGB, double FreeGB);

public sealed record StorageInfo(string Name, double? Temperature);

public sealed record FanInfo(string Name, double Rpm);

public sealed record NetworkInfo(double DownBytesPerSec, double UpBytesPerSec);
