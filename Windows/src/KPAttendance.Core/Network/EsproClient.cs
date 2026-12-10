using System.Globalization;
using System.Net;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;
using KPAttendance.Core.Formatting;
using KPAttendance.Core.Models;
using KPAttendance.Core.Storage;

namespace KPAttendance.Core.Network;

public enum EsproDuration
{
    CurrentMonth,
    StartThirtyDays,
    PreviousSalaryMonth
}

public static class EsproDurationExtensions
{
    public static string QueryValue(this EsproDuration d) => d switch
    {
        EsproDuration.CurrentMonth => "CURRENTMONTH",
        EsproDuration.StartThirtyDays => "STARTTHIRTYDAYS",
        EsproDuration.PreviousSalaryMonth => "PREVIOUSSALARYMONTH",
        _ => "CURRENTMONTH"
    };
}

public enum EsproErrorKind
{
    NotConfigured,
    SessionExpired,
    MonthOutsideWindow,
    NetworkFailure,
    UnexpectedResponse
}

public sealed class EsproException(EsproErrorKind kind, string message, Exception? innerException = null)
    : Exception(message, innerException)
{
    public EsproErrorKind Kind { get; } = kind;
}

public static partial class EsproAttendanceParser
{
    private sealed class RawRow
    {
        [JsonPropertyName("attendanceDate")] public string? AttendanceDate { get; set; }
        [JsonPropertyName("inTime")] public string? InTime { get; set; }
        [JsonPropertyName("outTime")] public string? OutTime { get; set; }
        [JsonPropertyName("totalHours")] public string? TotalHours { get; set; }
        [JsonPropertyName("statusName")] public string? StatusName { get; set; }
    }

    private sealed class Envelope
    {
        [JsonPropertyName("success")] public bool? Success { get; set; }
        [JsonPropertyName("status")] public string? Status { get; set; }
        [JsonPropertyName("message")] public string? Message { get; set; }
        [JsonPropertyName("errorMsg")] public string? ErrorMsg { get; set; }
        [JsonPropertyName("data")] public List<RawRow>? Data { get; set; }
    }

    private sealed class RefreshResponse
    {
        [JsonPropertyName("token")] public string? Token { get; set; }
        [JsonPropertyName("refreshToken")] public string? RefreshToken { get; set; }
        [JsonPropertyName("success")] public bool? Success { get; set; }
        [JsonPropertyName("message")] public string? Message { get; set; }
        [JsonPropertyName("data")] public RefreshNested? Data { get; set; }
    }

    private sealed class RefreshNested
    {
        [JsonPropertyName("token")] public string? Token { get; set; }
        [JsonPropertyName("refreshToken")] public string? RefreshToken { get; set; }
    }

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNameCaseInsensitive = true
    };

    [GeneratedRegex(@"^-+$")]
    private static partial Regex OnlyDashesRegex();

    [GeneratedRegex(@"^\d{1,2}:\d{2}(:\d{2})?$")]
    private static partial Regex TimeRegex();

    private static string CleanField(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return string.Empty;
        var trimmed = raw.Trim();
        if (trimmed == "—" || OnlyDashesRegex().IsMatch(trimmed)) return string.Empty;
        return trimmed;
    }

    public static (string Token, string? RefreshToken) ParseRefreshTokenResponse(string json)
    {
        RefreshResponse? decoded;
        try
        {
            decoded = JsonSerializer.Deserialize<RefreshResponse>(json, JsonOptions);
        }
        catch (Exception ex)
        {
            throw new EsproException(EsproErrorKind.UnexpectedResponse, "Unable to decode ESPro token refresh response.", ex);
        }

        if (decoded is null || decoded.Success == false)
        {
            throw new EsproException(
                EsproErrorKind.SessionExpired,
                "ESPro backup session expired. Reconnect ESPro in Settings to refresh fallback access.");
        }

        var newToken = CleanField(decoded.Token ?? decoded.Data?.Token);
        if (string.IsNullOrEmpty(newToken))
        {
            throw new EsproException(
                EsproErrorKind.SessionExpired,
                "ESPro backup session expired. Reconnect ESPro in Settings to refresh fallback access.");
        }

        var nextRefresh = CleanField(decoded.RefreshToken ?? decoded.Data?.RefreshToken);
        return (newToken, string.IsNullOrEmpty(nextRefresh) ? null : nextRefresh);
    }

    public static List<AttendanceDay> ParseAttendanceRows(string json, DateTimeOffset? referenceNow = null)
    {
        List<RawRow>? rows = null;
        try
        {
            using var doc = JsonDocument.Parse(json);
            if (doc.RootElement.ValueKind == JsonValueKind.Array)
            {
                rows = JsonSerializer.Deserialize<List<RawRow>>(json, JsonOptions);
            }
            else if (doc.RootElement.ValueKind == JsonValueKind.Object)
            {
                var envelope = JsonSerializer.Deserialize<Envelope>(json, JsonOptions);
                if (envelope is not null)
                {
                    if (envelope.Success == false ||
                        string.Equals(envelope.Status, "ERROR", StringComparison.OrdinalIgnoreCase))
                    {
                        var msg = CleanField(envelope.Message ?? envelope.ErrorMsg);
                        var lower = msg.ToLowerInvariant();
                        if (lower.Contains("token", StringComparison.Ordinal) ||
                            lower.Contains("unauth", StringComparison.Ordinal) ||
                            lower.Contains("expired", StringComparison.Ordinal) ||
                            lower.Contains("denied", StringComparison.Ordinal))
                        {
                            throw new EsproException(
                                EsproErrorKind.SessionExpired,
                                "ESPro backup session expired. Reconnect ESPro in Settings to refresh fallback access.");
                        }

                        throw new EsproException(
                            EsproErrorKind.UnexpectedResponse,
                            string.IsNullOrEmpty(msg) ? "ESPro returned an error response." : msg);
                    }

                    if (envelope.Data is null)
                    {
                        throw new EsproException(
                            EsproErrorKind.UnexpectedResponse,
                            "ESPro response did not include attendance rows.");
                    }

                    rows = envelope.Data;
                }
            }
        }
        catch (EsproException)
        {
            throw;
        }
        catch (Exception ex)
        {
            throw new EsproException(EsproErrorKind.UnexpectedResponse, "Unrecognized JSON payload from ESPro attendance API.", ex);
        }

        if (rows is null)
        {
            throw new EsproException(EsproErrorKind.UnexpectedResponse, "Unrecognized JSON payload from ESPro attendance API.");
        }

        var todayStart = IstTime.StartOfDay(referenceNow ?? IstTime.Now);
        var deduped = new Dictionary<string, AttendanceDay>(StringComparer.Ordinal);

        foreach (var row in rows)
        {
            var rawDate = CleanField(row.AttendanceDate);
            if (string.IsNullOrEmpty(rawDate) || !IstTime.TryParseAnyDate(rawDate, out var dayDate))
            {
                continue;
            }

            var normalizedDate = TimeFormatting.DdMmYyyy(dayDate);
            var inText = CleanField(row.InTime);
            var outText = CleanField(row.OutTime);
            var totalHoursRaw = CleanField(row.TotalHours);
            var rawStatus = CleanField(row.StatusName);

            var inDate = ParseTime(normalizedDate, inText);
            var outDate = ParseTime(normalizedDate, outText);
            var isToday = dayDate == todayStart;

            var status = ClassifyStatus(inDate, outDate, rawStatus, isToday);
            double? reportedDuration = null;
            if (status.Kind != AttendanceStatusKind.InProgress &&
                TimeFormatting.ParseHmsDuration(totalHoursRaw) is { } parsed)
            {
                if (!(Math.Abs(parsed) < 1e-6 && outDate is null))
                {
                    reportedDuration = parsed;
                }
            }

            deduped[normalizedDate] = new AttendanceDay(
                DateString: normalizedDate,
                Date: dayDate,
                InTimeText: string.IsNullOrEmpty(inText) ? "-" : inText,
                OutTimeText: string.IsNullOrEmpty(outText) ? "-" : outText,
                TotalHoursText: string.IsNullOrEmpty(totalHoursRaw) ? "-" : totalHoursRaw,
                RawStatusText: string.IsNullOrEmpty(rawStatus) ? status.Label : rawStatus,
                InDate: inDate,
                OutDate: outDate,
                ReportedDurationSeconds: reportedDuration,
                PunchInMillis: null,
                Status: status);
        }

        var list = deduped.Values.ToList();
        list.Sort((a, b) => b.Date.CompareTo(a.Date));
        return list;
    }

    private static DateTimeOffset? ParseTime(string dateString, string timeText)
    {
        if (string.IsNullOrEmpty(timeText) || !TimeRegex().IsMatch(timeText)) return null;
        var combined = $"{dateString} {timeText}";
        string[] formats = ["dd-MM-yyyy HH:mm:ss", "dd-MM-yyyy HH:mm"];
        if (DateTime.TryParseExact(
                combined,
                formats,
                CultureInfo.InvariantCulture,
                DateTimeStyles.None,
                out var dt))
        {
            return new DateTimeOffset(dt.Year, dt.Month, dt.Day, dt.Hour, dt.Minute, dt.Second, IstTime.Offset);
        }
        return null;
    }

    private static AttendanceStatus ClassifyStatus(
        DateTimeOffset? inDate,
        DateTimeOffset? outDate,
        string rawStatus,
        bool isToday)
    {
        var lower = rawStatus.ToLowerInvariant();
        if (lower.Contains("sunday", StringComparison.Ordinal)) return AttendanceStatus.Sunday;
        if (lower.Contains("holiday", StringComparison.Ordinal)) return AttendanceStatus.Holiday;
        if (lower.Contains("absent", StringComparison.Ordinal)) return AttendanceStatus.Absent;
        if (inDate is not null && outDate is null)
        {
            return isToday ? AttendanceStatus.InProgress : AttendanceStatus.Partial;
        }
        if (lower.Contains("present", StringComparison.Ordinal) || lower.Contains("late", StringComparison.Ordinal))
        {
            return AttendanceStatus.Present;
        }
        if (inDate is not null && outDate is not null) return AttendanceStatus.Present;
        if (!string.IsNullOrEmpty(rawStatus)) return AttendanceStatus.Other(rawStatus);
        return AttendanceStatus.Absent;
    }
}

public sealed record EsproSyncBundle(
    AttendanceSnapshot Selected,
    AttendanceSnapshot Current,
    EsproSession UpdatedSession);

public sealed record EsproPayPeriodSnapshots(
    IReadOnlyList<AttendanceSnapshot> Snapshots,
    EsproSession UpdatedSession);

public sealed class EsproClient : IDisposable
{
    public const string PortalUrl = "https://espro.christuniversity.in/ERP/";
    public static readonly Uri ApiBaseUri = new("https://espro.christuniversity.in:81/");
    private static readonly TimeSpan[] DefaultRetryDelays =
    [
        TimeSpan.FromMilliseconds(400),
        TimeSpan.FromMilliseconds(1200)
    ];

    private readonly HttpClient _http;
    private readonly IReadOnlyList<TimeSpan> _retryDelays;
    private readonly SemaphoreSlim _refreshLock = new(1, 1);
    private (string Token, string RefreshToken, EsproSession Refreshed, DateTimeOffset At)? _lastRefreshed;

    public EsproClient(HttpMessageHandler? customHandler = null, IReadOnlyList<TimeSpan>? retryDelays = null)
    {
        var handler = customHandler ?? new HttpClientHandler
        {
            UseCookies = true,
            CookieContainer = new CookieContainer(),
            AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate
        };
        _http = new HttpClient(handler, disposeHandler: true)
        {
            BaseAddress = ApiBaseUri,
            Timeout = TimeSpan.FromSeconds(30)
        };
        _retryDelays = retryDelays ?? DefaultRetryDelays;
    }

    public async Task<EsproSession> RefreshAccessTokenAsync(EsproSession session, CancellationToken ct = default)
    {
        var refreshToken = session.RefreshToken.Trim();
        if (string.IsNullOrEmpty(refreshToken))
        {
            throw new EsproException(EsproErrorKind.SessionExpired, "ESPro backup session expired.");
        }
        var accessToken = session.Token.Trim();

        await _refreshLock.WaitAsync(ct);
        try
        {
            if (_lastRefreshed is { } cached &&
                cached.Token == accessToken &&
                cached.RefreshToken == refreshToken &&
                (IstTime.Now - cached.At) < TimeSpan.FromSeconds(60))
            {
                return cached.Refreshed;
            }

            var (body, status) = await PerformRequestAsync(
                () =>
                {
                    var req = new HttpRequestMessage(HttpMethod.Post, "Public/Security/refresh");
                    ApplyCommonApiHeaders(req, accessToken, session.CampusIds);
                    req.Content = new StringContent(
                        JsonSerializer.Serialize(new { refreshToken }),
                        Encoding.UTF8,
                        "application/json");
                    return req;
                },
                ct);

            if (status is 400 or 401 or 403)
            {
                throw new EsproException(EsproErrorKind.SessionExpired, "ESPro backup session expired.");
            }
            if (IsTransientGatewayStatus(status))
            {
                throw new EsproException(
                    EsproErrorKind.UnexpectedResponse,
                    $"ESPro server is temporarily unavailable (HTTP {status} gateway error while refreshing ESPro session).");
            }
            if (status is < 200 or > 299)
            {
                throw new EsproException(
                    EsproErrorKind.UnexpectedResponse,
                    $"HTTP {status} while refreshing ESPro session.");
            }

            var (newToken, nextRefresh) = EsproAttendanceParser.ParseRefreshTokenResponse(body);
            var updated = session with
            {
                Token = newToken,
                RefreshToken = nextRefresh ?? session.RefreshToken,
                CapturedAt = IstTime.Now
            };
            _lastRefreshed = (accessToken, refreshToken, updated, IstTime.Now);
            return updated;
        }
        finally
        {
            _refreshLock.Release();
        }
    }

    public async Task<(List<AttendanceDay> Days, EsproSession UpdatedSession)> FetchDurationAsync(
        EsproDuration duration,
        EsproSession session,
        DateTimeOffset? referenceNow = null,
        CancellationToken ct = default)
    {
        try
        {
            var days = await FetchDurationOnceAsync(duration, session, referenceNow, ct);
            return (days, session);
        }
        catch (EsproException ex) when (ex.Kind == EsproErrorKind.SessionExpired)
        {
            var refreshed = await RefreshAccessTokenAsync(session, ct);
            var days = await FetchDurationOnceAsync(duration, refreshed, referenceNow, ct);
            return (days, refreshed);
        }
    }

    public async Task<EsproSyncBundle> FetchSyncBundleAsync(
        int selectedYear,
        int selectedMonthIndex,
        EsproSession session,
        EmployeeProfile? fallbackProfile = null,
        DateTimeOffset? referenceNow = null,
        CancellationToken ct = default)
    {
        var now = IstTime.ToIst(referenceNow ?? IstTime.Now);
        var (byDate, updatedSession) = await FetchMergedRecentDaysAsync(session, now, ct);
        var profile = ResolveProfile(updatedSession, fallbackProfile);
        var allDays = byDate.Values;

        var currentDays = allDays
            .Where(d => d.Date.Year == now.Year && d.Date.Month == now.Month)
            .OrderByDescending(d => d.Date)
            .ToList();

        var currentSnap = new AttendanceSnapshot(
            profile,
            currentDays,
            null,
            now,
            now.Year,
            now.Month,
            AttendanceDataSource.EsproFallback);

        if (selectedYear == now.Year && selectedMonthIndex == now.Month)
        {
            return new EsproSyncBundle(currentSnap, currentSnap, updatedSession);
        }

        var selectedDays = allDays
            .Where(d => d.Date.Year == selectedYear && d.Date.Month == selectedMonthIndex)
            .OrderByDescending(d => d.Date)
            .ToList();

        if (selectedDays.Count == 0)
        {
            throw new EsproException(
                EsproErrorKind.MonthOutsideWindow,
                $"ESPro backup only covers recent cycles ({selectedMonthIndex:00}/{selectedYear:0000} is outside its reporting window).");
        }

        var selectedSnap = new AttendanceSnapshot(
            profile,
            selectedDays,
            null,
            now,
            selectedYear,
            selectedMonthIndex,
            AttendanceDataSource.EsproFallback);

        return new EsproSyncBundle(selectedSnap, currentSnap, updatedSession);
    }

    public async Task<EsproPayPeriodSnapshots> FetchRecentWindowSnapshotsAsync(
        EsproSession session,
        EmployeeProfile? fallbackProfile = null,
        DateTimeOffset? referenceNow = null,
        CancellationToken ct = default)
    {
        var now = IstTime.ToIst(referenceNow ?? IstTime.Now);
        var (byDate, updatedSession) = await FetchMergedRecentDaysAsync(session, now, ct);
        var profile = ResolveProfile(updatedSession, fallbackProfile);

        var snapshots = byDate.Values
            .GroupBy(d => (d.Date.Year, d.Date.Month))
            .Select(g => new AttendanceSnapshot(
                profile,
                g.OrderByDescending(d => d.Date).ToList(),
                null,
                now,
                g.Key.Year,
                g.Key.Month,
                AttendanceDataSource.EsproFallback))
            .ToList();

        return new EsproPayPeriodSnapshots(snapshots, updatedSession);
    }

    private async Task<(Dictionary<string, AttendanceDay> ByDate, EsproSession UpdatedSession)> FetchMergedRecentDaysAsync(
        EsproSession session,
        DateTimeOffset referenceNow,
        CancellationToken ct)
    {
        var currentRes = await FetchDurationAsync(EsproDuration.CurrentMonth, session, referenceNow, ct);
        var active = currentRes.UpdatedSession;

        var thirtyTask = SafeFetchDurationAsync(EsproDuration.StartThirtyDays, active, referenceNow, ct);
        var prevTask = SafeFetchDurationAsync(EsproDuration.PreviousSalaryMonth, active, referenceNow, ct);
        await Task.WhenAll(thirtyTask, prevTask);

        // Preference order: CURRENTMONTH > STARTTHIRTYDAYS > PREVIOUSSALARYMONTH
        var byDate = new Dictionary<string, AttendanceDay>(StringComparer.Ordinal);
        foreach (var day in prevTask.Result) byDate[day.DateString] = day;
        foreach (var day in thirtyTask.Result) byDate[day.DateString] = day;
        foreach (var day in currentRes.Days) byDate[day.DateString] = day;

        return (byDate, active);
    }

    private async Task<List<AttendanceDay>> SafeFetchDurationAsync(
        EsproDuration duration,
        EsproSession session,
        DateTimeOffset referenceNow,
        CancellationToken ct)
    {
        try
        {
            var res = await FetchDurationAsync(duration, session, referenceNow, ct);
            return res.Days;
        }
        catch
        {
            return [];
        }
    }

    private static EmployeeProfile ResolveProfile(EsproSession session, EmployeeProfile? fallback)
    {
        var name = !string.IsNullOrEmpty(session.UserName)
            ? session.UserName
            : (fallback?.EmployeeName ?? session.LoginId);
        return new EmployeeProfile(fallback?.EmployeeId ?? string.Empty, name, fallback?.EmployeeCode ?? string.Empty);
    }

    private async Task<List<AttendanceDay>> FetchDurationOnceAsync(
        EsproDuration duration,
        EsproSession session,
        DateTimeOffset? referenceNow,
        CancellationToken ct)
    {
        var accessToken = session.Token.Trim();
        if (string.IsNullOrEmpty(accessToken))
        {
            throw new EsproException(EsproErrorKind.SessionExpired, "ESPro backup session expired.");
        }

        var (body, status) = await PerformRequestAsync(
            () =>
            {
                var req = new HttpRequestMessage(
                    HttpMethod.Post,
                    $"Protected/KPServiceNew/rest/getEmpAttendance?duration={duration.QueryValue()}");
                ApplyCommonApiHeaders(req, accessToken, session.CampusIds);
                req.Content = new StringContent("{}", Encoding.UTF8, "application/json");
                return req;
            },
            ct);

        if (status is 401 or 403)
        {
            throw new EsproException(EsproErrorKind.SessionExpired, "ESPro backup session expired.");
        }
        if (IsTransientGatewayStatus(status))
        {
            throw new EsproException(
                EsproErrorKind.UnexpectedResponse,
                $"ESPro server is temporarily unavailable (HTTP {status} gateway error).");
        }
        if (status is < 200 or > 299)
        {
            throw new EsproException(
                EsproErrorKind.UnexpectedResponse,
                $"HTTP {status} from ESPro attendance API.");
        }

        return EsproAttendanceParser.ParseAttendanceRows(body, referenceNow);
    }

    private static bool IsTransientGatewayStatus(int status) => status is 502 or 503 or 504;

    private static void ApplyCommonApiHeaders(HttpRequestMessage req, string accessToken, string campusIds)
    {
        if (!string.IsNullOrEmpty(accessToken))
        {
            req.Headers.TryAddWithoutValidation("Authorization", $"Bearer {accessToken}");
        }
        var cleanCampus = campusIds.Trim(',', ' ', '\t', '\r', '\n');
        req.Headers.TryAddWithoutValidation("x_jwt_id", "1");
        req.Headers.TryAddWithoutValidation("__campus_ids", string.IsNullOrEmpty(cleanCampus) ? "2" : cleanCampus);
        req.Headers.TryAddWithoutValidation("x_jwt_type", "EMP");
        req.Headers.TryAddWithoutValidation("Accept", "application/json, text/plain, */*");
        req.Headers.TryAddWithoutValidation("Origin", "https://espro.christuniversity.in");
        req.Headers.TryAddWithoutValidation("Referer", PortalUrl);
    }

    private async Task<(string Body, int StatusCode)> PerformRequestAsync(
        Func<HttpRequestMessage> buildRequest,
        CancellationToken ct)
    {
        var totalAttempts = 1 + _retryDelays.Count;
        for (var attempt = 0; attempt < totalAttempts; attempt++)
        {
            using var req = buildRequest();
            HttpResponseMessage res;
            try
            {
                res = await _http.SendAsync(req, ct);
            }
            catch (OperationCanceledException) when (!ct.IsCancellationRequested)
            {
                if (attempt < _retryDelays.Count)
                {
                    await Task.Delay(_retryDelays[attempt], ct);
                    continue;
                }
                throw new EsproException(EsproErrorKind.NetworkFailure, "ESPro network error: Request timed out.");
            }
            catch (HttpRequestException ex)
            {
                if (attempt < _retryDelays.Count)
                {
                    await Task.Delay(_retryDelays[attempt], ct);
                    continue;
                }
                throw new EsproException(EsproErrorKind.NetworkFailure, $"ESPro network error: {ex.Message}", ex);
            }
            catch (Exception ex) when (ex is not EsproException)
            {
                throw new EsproException(EsproErrorKind.NetworkFailure, $"ESPro network error: {ex.Message}", ex);
            }

            using (res)
            {
                var status = (int)res.StatusCode;
                var body = await res.Content.ReadAsStringAsync(ct);
                if (IsTransientGatewayStatus(status) && attempt < _retryDelays.Count)
                {
                    await Task.Delay(_retryDelays[attempt], ct);
                    continue;
                }
                return (body, status);
            }
        }

        throw new EsproException(EsproErrorKind.NetworkFailure, "ESPro network error: Exhausted retries.");
    }

    public void Dispose()
    {
        _refreshLock.Dispose();
        _http.Dispose();
    }
}
