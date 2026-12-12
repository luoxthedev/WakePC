using System.Diagnostics;

namespace WakePCAgent;

/// <summary>
/// Icône près de l'horloge. Clic droit : état, copier le code, mise à jour, journal, arrêter.
/// </summary>
public sealed class TrayContext : ApplicationContext
{
    private static readonly TimeSpan FirstCheck = TimeSpan.FromMinutes(2);
    private static readonly TimeSpan CheckEvery = TimeSpan.FromHours(6);

    private readonly AgentConfig _config;
    private readonly Sampler _sampler;
    private readonly Updater _updater;
    private readonly NotifyIcon _icon;
    private readonly ToolStripMenuItem _statusItem;
    private readonly ToolStripMenuItem _updateItem;
    private readonly System.Windows.Forms.Timer _statusTimer = new() { Interval = 3000 };
    private readonly System.Windows.Forms.Timer _updateTimer = new();
    private bool _checking;

    public TrayContext(AgentConfig config, Sampler sampler, Updater updater, string? updatedFrom)
    {
        _config = config;
        _sampler = sampler;
        _updater = updater;

        _statusItem = new ToolStripMenuItem("Mesure en cours…") { Enabled = false };
        _updateItem = new ToolStripMenuItem("Rechercher une mise à jour", null, (_, _) => CheckForUpdates(manual: true));

        var menu = new ContextMenuStrip();
        menu.Items.Add(new ToolStripMenuItem($"WakePC Agent {Program.Version}") { Enabled = false });
        menu.Items.Add(_statusItem);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(new ToolStripMenuItem("Copier le code d'accès", null, (_, _) => CopyToken()));
        menu.Items.Add(_updateItem);
        menu.Items.Add(new ToolStripMenuItem("Ouvrir le journal", null, (_, _) => OpenLog()));
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(new ToolStripMenuItem("Arrêter l'agent", null, (_, _) => Stop()));

        _icon = new NotifyIcon
        {
            Icon = LoadIcon(),
            Text = "WakePC Agent",
            ContextMenuStrip = menu,
            Visible = true,
        };
        _icon.DoubleClick += (_, _) => Balloon("WakePC Agent", StatusText(detailed: true));

        _statusTimer.Tick += (_, _) => RefreshStatus();
        _statusTimer.Start();
        RefreshStatus();

        {
            _updateTimer.Interval = (int)FirstCheck.TotalMilliseconds;
            _updateTimer.Tick += (_, _) =>
            {
                _updateTimer.Interval = (int)CheckEvery.TotalMilliseconds;
                CheckForUpdates(manual: false);
            };
            _updateTimer.Start();
        }

        if (updatedFrom != null)
            Balloon("WakePC Agent mis à jour", $"Version {updatedFrom} → {Program.Version}");
    }

    private void RefreshStatus()
    {
        var text = StatusText(detailed: false);
        _statusItem.Text = text;
        var tip = $"WakePC Agent · {text}";
        _icon.Text = tip.Length > 63 ? tip[..63] : tip;
    }

    private string StatusText(bool detailed)
    {
        var s = _sampler.Latest;
        if (s == null) return "Mesure en cours…";
        var parts = new List<string>();
        if (s.Cpu?.Load is double load)
            parts.Add(s.Cpu.Temperature is double t ? $"CPU {load:0} % · {t:0} °C" : $"CPU {load:0} %");
        if (s.Gpus.FirstOrDefault() is { Load: double gl } gpu)
            parts.Add(gpu.Temperature is double gt ? $"GPU {gl:0} % · {gt:0} °C" : $"GPU {gl:0} %");
        if (detailed && s.Memory != null)
            parts.Add($"RAM {s.Memory.UsedGB:0.0}/{s.Memory.TotalGB:0} Go");
        return parts.Count > 0 ? string.Join(detailed ? "\n" : "  ", parts) : "En marche";
    }

    private void CopyToken()
    {
        try
        {
            Clipboard.SetText(_config.Token);
            Balloon("Code d'accès copié", "Colle-le dans l'app iPhone (Réglages des perfs).");
        }
        catch (Exception ex)
        {
            Log.Write($"Presse-papiers : {ex.Message}");
        }
    }

    private static void OpenLog()
    {
        var path = Path.Combine(Program.DataDir, "agent.log");
        if (!File.Exists(path)) Log.Write("Journal ouvert.");
        try { Process.Start(new ProcessStartInfo("notepad.exe", $"\"{path}\"") { UseShellExecute = true }); }
        catch (Exception ex) { Log.Write($"Ouverture du journal : {ex.Message}"); }
    }

    private async void CheckForUpdates(bool manual)
    {
        if (_checking) return;
        _checking = true;
        _updateItem.Enabled = false;
        try
        {
            var update = await _updater.CheckAsync();
            if (update == null)
            {
                if (manual) Balloon("WakePC Agent", $"Déjà à jour (version {Program.Version}).");
                return;
            }
            Balloon("Mise à jour de WakePC Agent", $"Installation de la version {update.Version}…");
            await _updater.InstallAsync(update);
            Stop(); // la nouvelle version a été lancée
        }
        catch (Exception ex)
        {
            Log.Write($"Mise à jour : {ex.Message}");
            if (manual) Balloon("Mise à jour impossible", ex.Message, ToolTipIcon.Warning);
        }
        finally
        {
            _checking = false;
            _updateItem.Enabled = true;
        }
    }

    private void Balloon(string title, string text, ToolTipIcon icon = ToolTipIcon.Info) =>
        _icon.ShowBalloonTip(4000, title, text, icon);

    private void Stop()
    {
        _icon.Visible = false;
        ExitThread();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            _statusTimer.Dispose();
            _updateTimer.Dispose();
            _icon.Visible = false;
            _icon.Dispose();
        }
        base.Dispose(disposing);
    }

    private static Icon LoadIcon()
    {
        using var stream = typeof(TrayContext).Assembly.GetManifestResourceStream("WakePCAgent.icon.ico");
        return stream != null ? new Icon(stream) : SystemIcons.Application;
    }
}
