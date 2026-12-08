using System.Text.Json;
using KPAttendance.Core.Formatting;
using KPAttendance.Core.Models;
using KPAttendance.Core.Network;
using KPAttendance.Core.Storage;
using Xunit;

namespace KPAttendance.Core.Tests;

public sealed class ReleaseAndStorageTests
{
    [Fact]
    public void VersionComparisonAndReleaseDecoding_IncludesWindowsSetupAsset()
    {
        Assert.True(AppMetadata.IsNewerVersion("v1.1.12", "1.1.11"));
        Assert.True(AppMetadata.IsNewerVersion("1.2.0", "v1.1.9"));
        Assert.True(AppMetadata.IsNewerVersion("v2.0.0", "1.9.9"));
        Assert.False(AppMetadata.IsNewerVersion("v1.1.11", "1.1.11"));
        Assert.False(AppMetadata.IsNewerVersion("1.0.9", "1.1.11"));

        const string json = """
            {
              "tag_name": "v1.1.12",
              "name": "KP Attendance v1.1.12",
              "body": "### Added\n- Windows desktop release",
              "html_url": "https://github.com/ongkiii/KPAttendance/releases/tag/v1.1.12",
              "published_at": "2026-12-09T00:30:00Z",
              "assets": [
                {
                  "name": "KPAttendance-v1.1.12-macOS.zip",
                  "size": 123456,
                  "browser_download_url": "https://github.com/ongkiii/KPAttendance/releases/download/v1.1.12/KPAttendance-v1.1.12-macOS.zip"
                },
                {
                  "name": "KPAttendance-v1.1.12-unsigned.ipa",
                  "size": 880123,
                  "browser_download_url": "https://github.com/ongkiii/KPAttendance/releases/download/v1.1.12/KPAttendance-v1.1.12-unsigned.ipa"
                },
                {
                  "name": "KPAttendance-v1.1.12.apk",
                  "size": 2700000,
                  "browser_download_url": "https://github.com/ongkiii/KPAttendance/releases/download/v1.1.12/KPAttendance-v1.1.12.apk"
                },
                {
                  "name": "KPAttendance-v1.1.12-Windows-Setup.exe",
                  "size": 45000000,
                  "browser_download_url": "https://github.com/ongkiii/KPAttendance/releases/download/v1.1.12/KPAttendance-v1.1.12-Windows-Setup.exe"
                }
              ]
            }
            """;

        var decoded = JsonSerializer.Deserialize<GitHubReleaseInfo>(json);
        Assert.NotNull(decoded);
        Assert.Equal("v1.1.12", decoded!.TagName);
        Assert.EndsWith("KPAttendance-v1.1.12-Windows-Setup.exe", decoded.WindowsDownloadUrl);
        Assert.EndsWith("KPAttendance-v1.1.12-macOS.zip", decoded.MacDownloadUrl);
        Assert.EndsWith("KPAttendance-v1.1.12-unsigned.ipa", decoded.IpaDownloadUrl);
        Assert.EndsWith("KPAttendance-v1.1.12.apk", decoded.ApkDownloadUrl);
    }

    [Fact]
    public void SecretStoreAndSnapshotCache_RoundTripCleanly()
    {
        var tempRoot = Path.Combine(Path.GetTempPath(), $"kp-test-{Guid.NewGuid():N}");
        try
        {
            var secrets = new SecretStore(tempRoot, new PlaintextTestProtector());
            var creds = new PortalCredentials("angkit.bharadwaj", "Secret@123");
            secrets.SaveCredentials(creds);
            Assert.Equal(creds, secrets.LoadCredentials());

            var espro = new EsproSession("jwt-token", "refresh-token", "2", "angkit.bharadwaj", "ANGKIT BHARADWAJ", IstTime.MakeIst(2026, 12, 9, 9, 0, 0));
            secrets.SaveEsproSession(espro);
            Assert.Equal(espro, secrets.LoadEsproSession());

            secrets.ClearCredentials();
            Assert.Null(secrets.LoadCredentials());
            Assert.NotNull(secrets.LoadEsproSession());

            var dataStore = new AppDataStore(tempRoot);
            var day = new AttendanceDay(
                "08-12-2026",
                IstTime.MakeIst(2026, 12, 8),
                "08:50:00",
                "-",
                "-",
                "-",
                IstTime.MakeIst(2026, 12, 8, 8, 50, 0),
                null,
                null,
                null,
                AttendanceStatus.InProgress);

            var snap = new AttendanceSnapshot(
                new EmployeeProfile("1001", "ANGKIT"),
                [day],
                null,
                IstTime.MakeIst(2026, 12, 8, 9, 0, 0),
                2026,
                12,
                AttendanceDataSource.EsproFallback);

            dataStore.SaveMonthSnapshot(snap);
            var loaded = dataStore.LoadMonthSnapshot(2026, 12);
            Assert.NotNull(loaded);
            Assert.Equal(AttendanceDataSource.EsproFallback, loaded!.Source);
            Assert.Equal("08-12-2026", loaded.Days[0].DateString);
            Assert.Equal(AttendanceStatusKind.InProgress, loaded.Days[0].Status.Kind);
        }
        finally
        {
            if (Directory.Exists(tempRoot))
            {
                Directory.Delete(tempRoot, recursive: true);
            }
        }
    }
}
