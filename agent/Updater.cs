using System.Diagnostics;
using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text.Json;

namespace WakePCAgent;

/// <summary>
/// Mise à jour automatique : cherche la dernière release « agent-vX.Y.Z » du repo privé WakePC
/// (avec une clé GitHub en lecture seule), télécharge le nouvel .exe, le vérifie, puis redémarre dessus.
/// </summary>
public sealed class Updater
{
    private const string Repo = "luoxthedev/WakePC";
    // Anciennes releases « agent-vX.Y.Z », nouvelles releases communes app + agent « vX.Y.Z »
    private static readonly string[] TagPrefixes = { "agent-v", "v" };
    private const string AssetName = "WakePCAgent.exe";

    private static readonly HttpClient Http = CreateClient();
    private readonly string? _token;

    public Updater(string? githubToken) => _token = string.IsNullOrWhiteSpace(githubToken) ? null : githubToken.Trim();

    /// <summary>Le repo est public : la clé GitHub n'est plus obligatoire.</summary>
    public bool HasToken => _token != null;

    public sealed record UpdateInfo(Version Version, string Tag, long AssetId, long Size, string? Sha256);

    private static HttpClient CreateClient()
    {
        // Les redirections vers le stockage GitHub se font sans renvoyer la clé (comportement de .NET)
        var client = new HttpClient(new HttpClientHandler { AllowAutoRedirect = true }) { Timeout = TimeSpan.FromMinutes(5) };
        client.DefaultRequestHeaders.UserAgent.ParseAdd("WakePCAgent");
        client.DefaultRequestHeaders.Add("X-GitHub-Api-Version", "2022-11-28");
        return client;
    }

    private bool _anonymous; // clé refusée (expirée) : on continue sans

    private HttpRequestMessage Request(string url, string accept)
    {
        var req = new HttpRequestMessage(HttpMethod.Get, url);
        req.Headers.Accept.ParseAdd(accept);
        if (_token != null && !_anonymous)
            req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _token);
        return req;
    }

    /// <summary>Renvoie la mise à jour disponible, ou null si l'agent est déjà à jour.</summary>
    public async Task<UpdateInfo?> CheckAsync()
    {
        var url = $"https://api.github.com/repos/{Repo}/releases?per_page=30";
        var res = await Http.SendAsync(Request(url, "application/vnd.github+json"));
        if (res.StatusCode == HttpStatusCode.Unauthorized && _token != null && !_anonymous)
        {
            // Clé expirée ou révoquée : le repo étant public, on réessaie sans
            res.Dispose();
            _anonymous = true;
            res = await Http.SendAsync(Request(url, "application/vnd.github+json"));
        }
        using var response = res;
        if (res.StatusCode == HttpStatusCode.NotFound)
            throw new UpdateException("Releases introuvables (repo privé et pas de clé GitHub valide ?).");
        if (res.StatusCode == HttpStatusCode.Forbidden)
            throw new UpdateException("GitHub refuse la demande pour le moment (limite atteinte), nouvel essai plus tard.");
        res.EnsureSuccessStatusCode();

        using var doc = JsonDocument.Parse(await res.Content.ReadAsStringAsync());
        UpdateInfo? best = null;
        foreach (var release in doc.RootElement.EnumerateArray())
        {
            if (release.GetProperty("draft").GetBoolean() || release.GetProperty("prerelease").GetBoolean()) continue;
            var tag = release.GetProperty("tag_name").GetString() ?? "";
            var prefix = TagPrefixes.FirstOrDefault(p => tag.StartsWith(p));
            if (prefix == null || !Version.TryParse(tag[prefix.Length..], out var version)) continue;

            foreach (var asset in release.GetProperty("assets").EnumerateArray())
            {
                if (asset.GetProperty("name").GetString() != AssetName) continue;
                string? sha = null;
                if (asset.TryGetProperty("digest", out var digest) && digest.ValueKind == JsonValueKind.String)
                {
                    var d = digest.GetString() ?? "";
                    if (d.StartsWith("sha256:")) sha = d["sha256:".Length..];
                }
                var info = new UpdateInfo(version, tag, asset.GetProperty("id").GetInt64(), asset.GetProperty("size").GetInt64(), sha);
                if (best == null || info.Version > best.Version) best = info;
            }
        }

        if (best == null) return null;
        return best.Version > Version.Parse(Program.Version) ? best : null;
    }

    /// <summary>Télécharge, remplace l'exe et lance la nouvelle version. L'appelant doit ensuite se fermer.</summary>
    public async Task InstallAsync(UpdateInfo update)
    {
        var exe = Environment.ProcessPath ?? throw new UpdateException("Chemin de l'agent introuvable.");
        var dir = Path.GetDirectoryName(exe)!;
        var newPath = Path.Combine(dir, "WakePCAgent.new.exe");
        var oldPath = Path.Combine(dir, "WakePCAgent.old.exe");

        Log.Write($"Téléchargement de la version {update.Version}…");
        using (var res = await Http.SendAsync(
                   Request($"https://api.github.com/repos/{Repo}/releases/assets/{update.AssetId}", "application/octet-stream"),
                   HttpCompletionOption.ResponseHeadersRead))
        {
            res.EnsureSuccessStatusCode();
            await using var file = File.Create(newPath);
            await res.Content.CopyToAsync(file);
        }

        // Vérifications avant de remplacer quoi que ce soit
        var bytes = await File.ReadAllBytesAsync(newPath);
        if (bytes.Length != update.Size || bytes.Length < 2 || bytes[0] != 'M' || bytes[1] != 'Z')
        {
            File.Delete(newPath);
            throw new UpdateException("Fichier téléchargé invalide.");
        }
        if (update.Sha256 != null)
        {
            var hash = Convert.ToHexString(SHA256.HashData(bytes));
            if (!hash.Equals(update.Sha256, StringComparison.OrdinalIgnoreCase))
            {
                File.Delete(newPath);
                throw new UpdateException("Empreinte SHA-256 incorrecte : mise à jour annulée.");
            }
        }

        // Windows permet de renommer un .exe en cours d'exécution
        if (File.Exists(oldPath)) File.Delete(oldPath);
        File.Move(exe, oldPath);
        try
        {
            File.Move(newPath, exe);
            var psi = new ProcessStartInfo(exe) { UseShellExecute = false };
            foreach (var a in Program.RestartArgs) psi.ArgumentList.Add(a);
            psi.ArgumentList.Add("--updated-from");
            psi.ArgumentList.Add(Program.Version);
            psi.ArgumentList.Add("--wait-pid");
            psi.ArgumentList.Add(Environment.ProcessId.ToString());
            Process.Start(psi);
        }
        catch
        {
            // Retour à l'ancienne version
            if (File.Exists(exe)) File.Delete(exe);
            File.Move(oldPath, exe);
            throw;
        }
        Log.Write($"Mise à jour {Program.Version} → {update.Version} installée, redémarrage.");
    }

    /// <summary>Supprime les restes d'une mise à jour précédente.</summary>
    public static void CleanupOldFiles()
    {
        var exe = Environment.ProcessPath;
        if (exe == null) return;
        var dir = Path.GetDirectoryName(exe)!;
        foreach (var name in new[] { "WakePCAgent.old.exe", "WakePCAgent.new.exe" })
        {
            var path = Path.Combine(dir, name);
            for (int i = 0; i < 5 && File.Exists(path); i++)
            {
                try { File.Delete(path); }
                catch { Thread.Sleep(1000); }
            }
        }
    }
}

public sealed class UpdateException(string message) : Exception(message);
