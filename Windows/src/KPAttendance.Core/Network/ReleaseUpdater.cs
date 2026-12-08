using System.Globalization;
using System.Reflection;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace KPAttendance.Core.Network;

public static class AppMetadata
{
    public const string GithubOwner = "ongkiii";
    public const string GithubRepo = "KPAttendance";
    public const string RepoUrl = "https://github.com/ongkiii/KPAttendance";
    public const string ReleasesUrl = "https://github.com/ongkiii/KPAttendance/releases";
    public const string LatestReleaseApiUrl = "https://api.github.com/repos/ongkiii/KPAttendance/releases/latest";
    public const string AppUserModelId = "com.angkit.KPAttendance";
    public const string DefaultVersion = "1.1.11";

    public static string CurrentVersion
    {
        get
        {
            var info = Assembly.GetEntryAssembly()?
                .GetCustomAttribute<AssemblyInformationalVersionAttribute>()?
                .InformationalVersion;
            if (!string.IsNullOrWhiteSpace(info))
            {
                var main = info.Split('+')[0].Trim();
                if (!string.IsNullOrEmpty(main)) return main;
            }

            var asmVer = Assembly.GetEntryAssembly()?.GetName().Version;
            if (asmVer is not null && asmVer.Major >= 1)
            {
                return $"{asmVer.Major}.{asmVer.Minor}.{Math.Max(0, asmVer.Build)}";
            }

            return DefaultVersion;
        }
    }

    public static string CurrentBuildNumber
    {
        get
        {
            var info = Assembly.GetEntryAssembly()?
                .GetCustomAttribute<AssemblyInformationalVersionAttribute>()?
                .InformationalVersion;
            if (!string.IsNullOrWhiteSpace(info) && info.Contains("+build.", StringComparison.Ordinal))
            {
                var idx = info.IndexOf("+build.", StringComparison.Ordinal);
                return info[(idx + 7)..];
            }
            return "1";
        }
    }

    public static string VersionDisplayString => $"v{CurrentVersion} (build {CurrentBuildNumber})";

    public static bool IsNewerVersion(string candidate, string thanCurrent)
    {
        var lhs = ParseVersionComponents(candidate);
        var rhs = ParseVersionComponents(thanCurrent);
        int maxCount = Math.Max(lhs.Count, rhs.Count);
        if (maxCount == 0) return false;

        for (int i = 0; i < maxCount; i++)
        {
            int l = i < lhs.Count ? lhs[i] : 0;
            int r = i < rhs.Count ? rhs[i] : 0;
            if (l != r) return l > r;
        }

        return false;
    }

    private static List<int> ParseVersionComponents(string raw)
    {
        var cleaned = raw.Trim();
        if (cleaned.StartsWith("v", StringComparison.OrdinalIgnoreCase))
        {
            cleaned = cleaned[1..];
        }

        int dash = cleaned.IndexOf('-');
        if (dash >= 0) cleaned = cleaned[..dash];
        int plus = cleaned.IndexOf('+');
        if (plus >= 0) cleaned = cleaned[..plus];

        if (string.IsNullOrEmpty(cleaned)) return [];

        return cleaned.Split('.')
            .Select(p => int.TryParse(p, NumberStyles.Integer, CultureInfo.InvariantCulture, out var n) ? n : 0)
            .ToList();
    }
}

public sealed record GitHubReleaseAsset(
    [property: JsonPropertyName("name")] string Name,
    [property: JsonPropertyName("size")] long Size,
    [property: JsonPropertyName("browser_download_url")] string BrowserDownloadUrl);

public sealed record GitHubReleaseInfo(
    [property: JsonPropertyName("tag_name")] string TagName,
    [property: JsonPropertyName("name")] string Name,
    [property: JsonPropertyName("body")] string Body,
    [property: JsonPropertyName("html_url")] string HtmlUrl,
    [property: JsonPropertyName("published_at")] string? PublishedAt,
    [property: JsonPropertyName("assets")] IReadOnlyList<GitHubReleaseAsset> Assets)
{
    [JsonIgnore]
    public string? WindowsDownloadUrl => Assets
        .FirstOrDefault(a =>
        {
            var lower = a.Name.ToLowerInvariant();
            return lower.Contains("windows", StringComparison.Ordinal) &&
                   (lower.EndsWith(".exe", StringComparison.Ordinal) || lower.EndsWith(".msi", StringComparison.Ordinal));
        })?.BrowserDownloadUrl
        ?? Assets.FirstOrDefault(a => a.Name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))?.BrowserDownloadUrl;

    [JsonIgnore]
    public string? MacDownloadUrl => Assets
        .FirstOrDefault(a => a.Name.EndsWith(".zip", StringComparison.OrdinalIgnoreCase) &&
                             a.Name.Contains("macos", StringComparison.OrdinalIgnoreCase))
        ?.BrowserDownloadUrl;

    [JsonIgnore]
    public string? IpaDownloadUrl => Assets
        .FirstOrDefault(a => a.Name.EndsWith(".ipa", StringComparison.OrdinalIgnoreCase))
        ?.BrowserDownloadUrl;

    [JsonIgnore]
    public string? ApkDownloadUrl => Assets
        .FirstOrDefault(a => a.Name.EndsWith(".apk", StringComparison.OrdinalIgnoreCase))
        ?.BrowserDownloadUrl;
}

public sealed record ReleaseCheckResult(
    GitHubReleaseInfo? Release,
    bool HasUpdateAvailable,
    string? ErrorMessage);

public sealed class ReleaseUpdater : IDisposable
{
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNameCaseInsensitive = true
    };

    private readonly HttpClient _http;

    public ReleaseUpdater(HttpClient? httpClient = null)
    {
        _http = httpClient ?? new HttpClient
        {
            Timeout = TimeSpan.FromSeconds(20)
        };
    }

    public async Task<ReleaseCheckResult> CheckForUpdatesAsync(CancellationToken ct = default)
    {
        try
        {
            using var req = new HttpRequestMessage(HttpMethod.Get, AppMetadata.LatestReleaseApiUrl);
            req.Headers.TryAddWithoutValidation("Accept", "application/vnd.github+json");
            req.Headers.TryAddWithoutValidation("User-Agent", $"KPAttendance-Windows/{AppMetadata.CurrentVersion}");

            using var res = await _http.SendAsync(req, ct);
            int code = (int)res.StatusCode;
            if (code == 404)
            {
                return new ReleaseCheckResult(null, false, "No published releases yet on GitHub.");
            }
            if (code is < 200 or > 299)
            {
                return new ReleaseCheckResult(null, false, $"GitHub Releases returned HTTP {code}.");
            }

            var json = await res.Content.ReadAsStringAsync(ct);
            var decoded = JsonSerializer.Deserialize<GitHubReleaseInfo>(json, JsonOptions);
            if (decoded is null)
            {
                return new ReleaseCheckResult(null, false, "Could not decode GitHub Releases metadata.");
            }

            var newer = AppMetadata.IsNewerVersion(decoded.TagName, AppMetadata.CurrentVersion);
            return new ReleaseCheckResult(decoded, newer, null);
        }
        catch (Exception ex)
        {
            return new ReleaseCheckResult(null, false, $"Unable to check updates: {ex.Message}");
        }
    }

    public void Dispose() => _http.Dispose();
}
