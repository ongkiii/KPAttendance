using System.Net;
using System.Text;
using KPAttendance.Core.Formatting;
using KPAttendance.Core.Models;
using KPAttendance.Core.Storage;

namespace KPAttendance.Core.Network;

public enum KnowledgeProErrorKind
{
    InvalidCredentials,
    AccountLocked,
    CooldownActive,
    AlreadyLoggedInElsewhere,
    SurveyDialogRequired,
    NetworkFailure,
    UnexpectedResponse,
    ParseError
}

public sealed class KnowledgeProException : Exception
{
    public KnowledgeProErrorKind Kind { get; }
    public AttendanceParseErrorKind? ParseErrorKind { get; }

    public KnowledgeProException(
        KnowledgeProErrorKind kind,
        string message,
        AttendanceParseErrorKind? parseErrorKind = null,
        Exception? innerException = null)
        : base(message, innerException)
    {
        Kind = kind;
        ParseErrorKind = parseErrorKind;
    }

    public bool IsAuthBlocker => Kind is
        KnowledgeProErrorKind.InvalidCredentials or
        KnowledgeProErrorKind.AccountLocked or
        KnowledgeProErrorKind.CooldownActive or
        KnowledgeProErrorKind.AlreadyLoggedInElsewhere or
        KnowledgeProErrorKind.SurveyDialogRequired;

    public bool IsRetryableNetworkError => Kind switch
    {
        KnowledgeProErrorKind.NetworkFailure or KnowledgeProErrorKind.UnexpectedResponse => true,
        KnowledgeProErrorKind.ParseError => ParseErrorKind == AttendanceParseErrorKind.InvalidHtml,
        _ => false
    };
}

public sealed record SyncBundleResult(AttendanceSnapshot Selected, AttendanceSnapshot Current);

public sealed class KnowledgeProClient : IDisposable
{
    public static readonly Uri BaseUri = new("https://kp.christuniversity.in/KnowledgePro/");

    private const string UserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 Edg/131.0.0.0";

    private static readonly string[] MonthNames =
    [
        "JANUARY", "FEBRUARY", "MARCH", "APRIL", "MAY", "JUNE",
        "JULY", "AUGUST", "SEPTEMBER", "OCTOBER", "NOVEMBER", "DECEMBER"
    ];

    private readonly SemaphoreSlim _operationLock = new(1, 1);
    private readonly Func<HttpMessageHandler>? _customHandlerFactory;
    private readonly object _sessionSync = new();
    private HttpClient _http;
    private volatile bool _isAuthenticated;
    private volatile bool _hasPrimedAttendanceSession;

    public KnowledgeProClient(Func<HttpMessageHandler>? customHandlerFactory = null)
    {
        _customHandlerFactory = customHandlerFactory;
        _http = CreateHttpClient();
    }

    private HttpClient CreateHttpClient()
    {
        HttpMessageHandler handler = _customHandlerFactory?.Invoke() ?? new HttpClientHandler
        {
            CookieContainer = new CookieContainer(),
            UseCookies = true,
            AllowAutoRedirect = true,
            AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate
        };

        return new HttpClient(handler, disposeHandler: true)
        {
            BaseAddress = BaseUri,
            Timeout = TimeSpan.FromSeconds(45)
        };
    }

    public void ClearSession()
    {
        lock (_sessionSync)
        {
            _isAuthenticated = false;
            _hasPrimedAttendanceSession = false;
            var old = _http;
            _http = CreateHttpClient();
            old.Dispose();
        }
    }

    public async Task LogoutFromServerAsync(CancellationToken ct = default)
    {
        await _operationLock.WaitAsync(ct);
        try
        {
            await LogoutFromServerInternalAsync(ct);
        }
        finally
        {
            _operationLock.Release();
        }
    }

    private async Task LogoutFromServerInternalAsync(CancellationToken ct)
    {
        try
        {
            if (!_isAuthenticated) return;
            using var req = CreateGetRequest("LogoutAction.do?method=logout");
            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeoutCts.CancelAfter(TimeSpan.FromSeconds(5));
            await _http.SendAsync(req, timeoutCts.Token);
        }
        catch
        {
            // Best-effort cleanup so exit/failure paths never mask real errors.
        }
        finally
        {
            ClearSession();
        }
    }

    public void LogoutSynchronouslyOnQuit(double timeoutSeconds = 0.8)
    {
        if (!_isAuthenticated)
        {
            ClearSession();
            return;
        }

        try
        {
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(timeoutSeconds));
            HttpClient clientSnapshot;
            lock (_sessionSync)
            {
                clientSnapshot = _http;
                _isAuthenticated = false;
                _hasPrimedAttendanceSession = false;
            }
            using var req = CreateGetRequest("LogoutAction.do?method=logout");
            clientSnapshot.SendAsync(req, cts.Token).GetAwaiter().GetResult();
        }
        catch
        {
        }
        finally
        {
            ClearSession();
        }
    }

    public async Task<SyncBundleResult> FetchSyncBundleAsync(
        int selectedYear,
        int selectedMonthIndex,
        PortalCredentials credentials,
        bool releaseSessionAfterSync,
        CancellationToken ct = default)
    {
        await _operationLock.WaitAsync(ct);
        try
        {
            var now = IstTime.Now;
            bool isViewingCurrent = selectedYear == now.Year && selectedMonthIndex == now.Month;

            try
            {
                var currentSnap = await FetchCurrentMonthInternalAsync(credentials, ct);
                var selectedSnap = isViewingCurrent
                    ? currentSnap
                    : await FetchMonthInternalAsync(selectedYear, selectedMonthIndex, credentials, ct);

                if (releaseSessionAfterSync)
                {
                    await LogoutFromServerInternalAsync(ct);
                }

                return new SyncBundleResult(selectedSnap, currentSnap);
            }
            catch
            {
                if (releaseSessionAfterSync)
                {
                    await LogoutFromServerInternalAsync(CancellationToken.None);
                }
                throw;
            }
        }
        finally
        {
            _operationLock.Release();
        }
    }

    public async Task<IReadOnlyList<AttendanceSnapshot>> FetchPayPeriodMonthsAsync(
        int startYear,
        int startMonth,
        int endYear,
        int endMonth,
        PortalCredentials credentials,
        bool releaseSessionAfterSync,
        CancellationToken ct = default)
    {
        await _operationLock.WaitAsync(ct);
        try
        {
            var now = IstTime.Now;
            var results = new List<AttendanceSnapshot>();
            try
            {
                var currentSnap = await FetchCurrentMonthInternalAsync(credentials, ct);
                results.Add(currentSnap);

                AttendanceSnapshot startSnap = (startYear == now.Year && startMonth == now.Month)
                    ? currentSnap
                    : await FetchMonthInternalAsync(startYear, startMonth, credentials, ct);
                if (!ReferenceEquals(startSnap, currentSnap))
                {
                    results.Add(startSnap);
                }

                if (!(endYear == now.Year && endMonth == now.Month) &&
                    !(endYear == startYear && endMonth == startMonth))
                {
                    var endSnap = await FetchMonthInternalAsync(endYear, endMonth, credentials, ct);
                    results.Add(endSnap);
                }

                if (releaseSessionAfterSync)
                {
                    await LogoutFromServerInternalAsync(ct);
                }

                return results;
            }
            catch
            {
                if (releaseSessionAfterSync)
                {
                    await LogoutFromServerInternalAsync(CancellationToken.None);
                }
                throw;
            }
        }
        finally
        {
            _operationLock.Release();
        }
    }

    private async Task LoginInternalAsync(PortalCredentials credentials, CancellationToken ct)
    {
        ClearSession();

        // Step 1: Prime JSESSIONID cookie.
        _ = await PerformGetAsync("LoginAction.do?method=loginAction", ct);

        // Step 2: AJAX credential check.
        var ajaxReply = (await PerformFormPostAsync(
            "LoginAction.do?method=ajaxCallForlogin",
            [("userName", credentials.Username), ("password", credentials.Password)],
            isAjax: true,
            ct)).Trim();

        ValidateAjaxLoginReply(ajaxReply);

        // Step 3: Optional data-collection prompt check.
        _ = await PerformFormPostAsync(
            "LoginAction.do?method=checkDataCollectionOpen",
            [("userName", credentials.Username)],
            isAjax: true,
            ct);

        // Step 4: Finalize home page session state.
        var homeHtml = await PerformGetAsync("LoginAction.do?method=loginAction&homePage=yes", ct);
        if (AttendanceHtmlParser.IsLoginPage(homeHtml))
        {
            throw new KnowledgeProException(
                KnowledgeProErrorKind.UnexpectedResponse,
                "Portal redirected back to login after sign-in.");
        }

        _isAuthenticated = true;
    }

    private async Task<AttendanceSnapshot> FetchCurrentMonthInternalAsync(
        PortalCredentials credentials,
        CancellationToken ct)
    {
        var now = IstTime.Now;
        return await WithAutoReloginAsync(credentials, async () =>
        {
            var html = await PerformGetAsync(
                "empViewMyAttendance.do?method=viewMyAttendance&viewEmpAttendance=false&menuName=View%20My%20Attendance&menuId=502&flag=false&otpRequired=null&otpInstance=null",
                ct);
            var snapshot = AttendanceHtmlParser.ParseAttendancePage(html, now.Year, now.Month, IstTime.Now);
            _hasPrimedAttendanceSession = true;

            if (AttendanceHtmlParser.NeedsWorkDiaryOutTimeBackfill(snapshot, IstTime.Now))
            {
                try
                {
                    var wdHtml = await PerformGetAsync(
                        "employeeWorkDiary.do?method=initEmployeeWorkDiary&menuName=Work%20Diary&menuId=782&flag=false&otpRequired=null&otpInstance=null",
                        ct);
                    var diaryEntries = AttendanceHtmlParser.ParseWorkDiaryPunchTimes(wdHtml);
                    return AttendanceHtmlParser.MergeWorkDiaryPunchTimes(snapshot, diaryEntries);
                }
                catch (AttendanceParseException parseEx) when (parseEx.Kind == AttendanceParseErrorKind.SessionExpired)
                {
                    throw;
                }
                catch
                {
                    return snapshot;
                }
            }

            return snapshot;
        }, ct);
    }

    private async Task<AttendanceSnapshot> FetchMonthInternalAsync(
        int year,
        int monthIndex,
        PortalCredentials credentials,
        CancellationToken ct)
    {
        if (monthIndex is < 1 or > 12)
        {
            throw new KnowledgeProException(
                KnowledgeProErrorKind.UnexpectedResponse,
                $"Invalid month index: {monthIndex}");
        }

        if (!_hasPrimedAttendanceSession)
        {
            _ = await FetchCurrentMonthInternalAsync(credentials, ct);
        }

        var monthName = MonthNames[monthIndex - 1];
        return await WithAutoReloginAsync(credentials, async () =>
        {
            var initHtml = await PerformGetAsync("empViewMyAttendance.do?method=getPreviousMonthsAttnDetails", ct);
            if (AttendanceHtmlParser.IsLoginPage(initHtml))
            {
                throw new AttendanceParseException(AttendanceParseErrorKind.SessionExpired);
            }

            var hidden = AttendanceHtmlParser.ExtractHiddenInputs(initHtml);
            var formName = hidden.GetValueOrDefault("formName", "viewMyAttendanceForm");
            var tempyear = hidden.GetValueOrDefault("tempyear", string.Empty);

            var resultHtml = await PerformFormPostAsync(
                "empViewMyAttendance.do",
                [
                    ("formName", formName),
                    ("method", "viewPreviousMonthAttendance"),
                    ("tempyear", tempyear),
                    ("year", year.ToString()),
                    ("months", monthName)
                ],
                isAjax: false,
                ct);

            return AttendanceHtmlParser.ParseAttendancePage(resultHtml, year, monthIndex, IstTime.Now);
        }, ct);
    }

    private async Task<T> WithAutoReloginAsync<T>(
        PortalCredentials credentials,
        Func<Task<T>> operation,
        CancellationToken ct)
    {
        if (!_isAuthenticated)
        {
            await LoginInternalAsync(credentials, ct);
        }

        try
        {
            return await operation();
        }
        catch (AttendanceParseException parseEx) when (parseEx.Kind == AttendanceParseErrorKind.SessionExpired)
        {
            await LoginInternalAsync(credentials, ct);
            try
            {
                return await operation();
            }
            catch (AttendanceParseException innerParseEx)
            {
                throw new KnowledgeProException(
                    KnowledgeProErrorKind.ParseError,
                    innerParseEx.Message,
                    innerParseEx.Kind,
                    innerParseEx);
            }
        }
        catch (AttendanceParseException parseEx)
        {
            throw new KnowledgeProException(
                KnowledgeProErrorKind.ParseError,
                parseEx.Message,
                parseEx.Kind,
                parseEx);
        }
    }

    private static void ValidateAjaxLoginReply(string reply)
    {
        switch (reply)
        {
            case "true":
                throw new KnowledgeProException(
                    KnowledgeProErrorKind.CooldownActive,
                    "Portal login cooldown is active. Please wait a moment before signing in again.");
            case "notAllowMultiple":
                throw new KnowledgeProException(
                    KnowledgeProErrorKind.AlreadyLoggedInElsewhere,
                    "KnowledgePro reports another active session. Log out of other tabs/browsers or wait for the session to expire.");
            case "please Enter Valid":
            case "attempt1":
                throw new KnowledgeProException(
                    KnowledgeProErrorKind.InvalidCredentials,
                    "Invalid username or password.");
            case "attempt2":
                throw new KnowledgeProException(
                    KnowledgeProErrorKind.InvalidCredentials,
                    "Invalid password (2 attempts left).");
            case "attempt3":
                throw new KnowledgeProException(
                    KnowledgeProErrorKind.InvalidCredentials,
                    "Invalid password (1 attempt left).");
            case "attempt4":
                throw new KnowledgeProException(
                    KnowledgeProErrorKind.InvalidCredentials,
                    "Invalid password (last attempt before lock).");
            case "userLocked":
            case "userLocked1":
                throw new KnowledgeProException(
                    KnowledgeProErrorKind.AccountLocked,
                    "Your KnowledgePro account is locked. Please reset or unlock it on the portal.");
        }
    }

    private static HttpRequestMessage CreateGetRequest(string relativeUrl)
    {
        var req = new HttpRequestMessage(HttpMethod.Get, relativeUrl);
        req.Headers.TryAddWithoutValidation("User-Agent", UserAgent);
        return req;
    }

    private async Task<string> PerformGetAsync(string relativeUrl, CancellationToken ct)
    {
        using var req = CreateGetRequest(relativeUrl);
        return await ExecuteStringRequestAsync(req, ct);
    }

    private async Task<string> PerformFormPostAsync(
        string relativeUrl,
        IEnumerable<(string Key, string Value)> fields,
        bool isAjax,
        CancellationToken ct)
    {
        using var req = new HttpRequestMessage(HttpMethod.Post, relativeUrl);
        req.Headers.TryAddWithoutValidation("User-Agent", UserAgent);
        if (isAjax)
        {
            req.Headers.TryAddWithoutValidation("X-Requested-With", "XMLHttpRequest");
        }

        var encoded = EncodeFormUrlEncoded(fields);
        req.Content = new StringContent(encoded, Encoding.UTF8, "application/x-www-form-urlencoded");
        return await ExecuteStringRequestAsync(req, ct);
    }

    public static string EncodeFormUrlEncoded(IEnumerable<(string Key, string Value)> fields)
    {
        static string Escape(string s)
        {
            var sb = new StringBuilder(s.Length);
            var utf8 = Encoding.UTF8.GetBytes(s);
            foreach (var b in utf8)
            {
                if (b == (byte)' ')
                {
                    sb.Append('+');
                }
                else if ((b is >= (byte)'a' and <= (byte)'z') ||
                         (b is >= (byte)'A' and <= (byte)'Z') ||
                         (b is >= (byte)'0' and <= (byte)'9') ||
                         b is (byte)'-' or (byte)'.' or (byte)'_' or (byte)'*')
                {
                    sb.Append((char)b);
                }
                else
                {
                    sb.Append($"%{b:X2}");
                }
            }
            return sb.ToString();
        }

        return string.Join('&', fields.Select(f => $"{Escape(f.Key)}={Escape(f.Value)}"));
    }

    private async Task<string> ExecuteStringRequestAsync(HttpRequestMessage request, CancellationToken ct)
    {
        HttpResponseMessage response;
        try
        {
            response = await _http.SendAsync(request, ct);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            throw new KnowledgeProException(KnowledgeProErrorKind.NetworkFailure, "Network error: The request timed out.");
        }
        catch (HttpRequestException ex)
        {
            throw new KnowledgeProException(KnowledgeProErrorKind.NetworkFailure, $"Network error: {ex.Message}", innerException: ex);
        }
        catch (Exception ex) when (ex is not KnowledgeProException)
        {
            throw new KnowledgeProException(KnowledgeProErrorKind.NetworkFailure, $"Network error: {ex.Message}", innerException: ex);
        }

        using (response)
        {
            int status = (int)response.StatusCode;
            if (status is < 200 or >= 400)
            {
                throw new KnowledgeProException(KnowledgeProErrorKind.NetworkFailure, $"Network error: HTTP {status}");
            }

            var bytes = await response.Content.ReadAsByteArrayAsync(ct);
            try
            {
                return Encoding.UTF8.GetString(bytes);
            }
            catch
            {
                return Encoding.Latin1.GetString(bytes);
            }
        }
    }

    public void Dispose()
    {
        _operationLock.Dispose();
        _http.Dispose();
    }
}
