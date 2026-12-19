using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;
using KPAttendance.Core.Formatting;
using KPAttendance.Core.Models;

namespace KPAttendance.Core.Network;

public enum AttendanceParseErrorKind
{
    InvalidHtml,
    SessionExpired,
    AttendanceTableNotFound
}

public sealed class AttendanceParseException(AttendanceParseErrorKind kind, string? message = null)
    : Exception(message ?? DefaultMessage(kind))
{
    public AttendanceParseErrorKind Kind { get; } = kind;

    private static string DefaultMessage(AttendanceParseErrorKind kind) => kind switch
    {
        AttendanceParseErrorKind.InvalidHtml => "Could not parse the KnowledgePro HTML response.",
        AttendanceParseErrorKind.SessionExpired => "KnowledgePro session expired and requires authentication.",
        AttendanceParseErrorKind.AttendanceTableNotFound => "Could not locate the attendance table in the portal response.",
        _ => "Attendance parse error."
    };
}

public sealed record WorkDiaryPunchEntry(string DateString, DateTimeOffset? InDate, DateTimeOffset? OutDate);

public static partial class AttendanceHtmlParser
{
    private sealed record HtmlInputTag(string Id, string Name, string Value);
    private sealed record HtmlTableRow(IReadOnlyList<string> Cells, long? InlinePunchInMillis);

    [GeneratedRegex(@"(?<!\d)(\d{2})/(\d{2})/(\d{4})(?!\d)")]
    private static partial Regex WorkDiaryDateRegex();

    [GeneratedRegex(@"\bIn\s*:\s*(\d{1,2}:\d{2}(?::\d{2})?\s*(?:AM|PM)|\d{1,2}:\d{2}(?::\d{2})?)", RegexOptions.IgnoreCase)]
    private static partial Regex WorkDiaryInRegex();

    [GeneratedRegex(@"\bOut\s*:\s*(\d{1,2}:\d{2}(?::\d{2})?\s*(?:AM|PM)|\d{1,2}:\d{2}(?::\d{2})?)", RegexOptions.IgnoreCase)]
    private static partial Regex WorkDiaryOutRegex();

    [GeneratedRegex(@"<!--[\s\S]*?-->|<script\b[^>]*>[\s\S]*?</script>|<style\b[^>]*>[\s\S]*?</style>", RegexOptions.IgnoreCase)]
    private static partial Regex NoiseBlocksRegex();

    [GeneratedRegex(@"<table\b[^>]*>|</table>", RegexOptions.IgnoreCase)]
    private static partial Regex TableTokenRegex();

    [GeneratedRegex(@"<tr\b[^>]*>", RegexOptions.IgnoreCase)]
    private static partial Regex TrStartRegex();

    [GeneratedRegex(@"<t[dh]\b[^>]*>", RegexOptions.IgnoreCase)]
    private static partial Regex CellStartRegex();

    [GeneratedRegex(@"</t[dh]>", RegexOptions.IgnoreCase)]
    private static partial Regex CellEndRegex();

    [GeneratedRegex(@"<input\b([^>]*)>", RegexOptions.IgnoreCase)]
    private static partial Regex InputTagRegex();

    [GeneratedRegex(@"<[^>]+>")]
    private static partial Regex AnyTagRegex();

    [GeneratedRegex(@"^\d{1,2}:\d{2}(:\d{2})?$")]
    private static partial Regex TimePatternRegex();

    public static bool IsLoginPage(string html)
    {
        if (string.IsNullOrEmpty(html)) return false;
        var lower = html.ToLowerInvariant();
        return lower.Contains("name=\"loginform\"", StringComparison.Ordinal) ||
               lower.Contains("name='loginform'", StringComparison.Ordinal) ||
               lower.Contains("session has expired", StringComparison.Ordinal) ||
               lower.Contains("ajaxcallforlogin", StringComparison.Ordinal);
    }

    public static Dictionary<string, string> ExtractHiddenInputs(string html)
    {
        var cleaned = StripNoiseBlocks(html);
        var result = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var tag in ExtractInputTags(cleaned))
        {
            if (string.IsNullOrEmpty(tag.Name)) continue;
            result[tag.Name] = tag.Value;
        }
        return result;
    }

    public static AttendanceSnapshot ParseAttendancePage(
        string html,
        int year,
        int monthIndex,
        DateTimeOffset? referenceNow = null)
    {
        if (IsLoginPage(html))
        {
            throw new AttendanceParseException(AttendanceParseErrorKind.SessionExpired);
        }

        var now = IstTime.ToIst(referenceNow ?? IstTime.Now);
        var cleaned = StripNoiseBlocks(html);
        var inputs = ExtractInputTags(cleaned);

        long? presentTimeMillis = null;
        foreach (var input in inputs)
        {
            if (string.Equals(input.Id, "presentTime", StringComparison.OrdinalIgnoreCase) &&
                long.TryParse(input.Value.Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out var parsedPresent))
            {
                presentTimeMillis = parsedPresent;
                break;
            }
        }

        var punchInInputs = new List<long?>();
        foreach (var input in inputs)
        {
            if (string.Equals(input.Name, "punchInTimeMilliSec", StringComparison.OrdinalIgnoreCase))
            {
                punchInInputs.Add(
                    long.TryParse(input.Value.Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out var ms)
                        ? ms
                        : null);
            }
        }

        var tables = ExtractIsolatedTables(cleaned);
        if (tables.Count == 0)
        {
            throw new AttendanceParseException(AttendanceParseErrorKind.AttendanceTableNotFound);
        }

        var profile = ParseProfile(tables);
        var days = ParseAttendanceRows(tables, punchInInputs, now);

        return new AttendanceSnapshot(
            Profile: profile,
            Days: days,
            ServerPresentTimeMillis: presentTimeMillis,
            FetchedAt: now,
            Year: year,
            MonthIndex: monthIndex,
            Source: AttendanceDataSource.KnowledgePro);
    }

    /// <summary>Parses KnowledgePro employeeWorkDiary.do week cells (dd/MM/yyyy, In : hh:mm AM, Out : hh:mm PM).</summary>
    public static IReadOnlyDictionary<string, WorkDiaryPunchEntry> ParseWorkDiaryPunchTimes(string html)
    {
        if (IsLoginPage(html))
        {
            throw new AttendanceParseException(AttendanceParseErrorKind.SessionExpired);
        }

        var cleaned = StripNoiseBlocks(html);
        var tables = ExtractIsolatedTables(cleaned);
        if (tables.Count == 0)
        {
            return new Dictionary<string, WorkDiaryPunchEntry>(StringComparer.Ordinal);
        }

        var entries = new Dictionary<string, WorkDiaryPunchEntry>(StringComparer.Ordinal);
        foreach (var tableHtml in tables)
        {
            foreach (var row in ExtractRows(tableHtml))
            {
                foreach (var cell in row.Cells)
                {
                    var dateMatch = WorkDiaryDateRegex().Match(cell);
                    if (!dateMatch.Success) continue;

                    var normalizedDate = $"{dateMatch.Groups[1].Value}-{dateMatch.Groups[2].Value}-{dateMatch.Groups[3].Value}";
                    if (!IstTime.TryParseDateDdMmYyyy(normalizedDate, out _)) continue;

                    DateTimeOffset? inDate = null;
                    var inMatch = WorkDiaryInRegex().Match(cell);
                    if (inMatch.Success)
                    {
                        inDate = ParseWorkDiaryDateTime(normalizedDate, inMatch.Groups[1].Value);
                    }

                    DateTimeOffset? outDate = null;
                    var outMatch = WorkDiaryOutRegex().Match(cell);
                    if (outMatch.Success)
                    {
                        outDate = ParseWorkDiaryDateTime(normalizedDate, outMatch.Groups[1].Value);
                    }

                    if (inDate is not null || outDate is not null)
                    {
                        entries[normalizedDate] = new WorkDiaryPunchEntry(normalizedDate, inDate, outDate);
                    }
                }
            }
        }

        return entries;
    }

    public static bool NeedsWorkDiaryOutTimeBackfill(AttendanceSnapshot snapshot, DateTimeOffset? referenceNow = null)
    {
        var now = IstTime.ToIst(referenceNow ?? IstTime.Now);
        foreach (var day in snapshot.Days)
        {
            if (day.InDate is null || day.OutDate is not null) continue;
            if (day.Status.Kind is not (AttendanceStatusKind.InProgress or AttendanceStatusKind.Partial)) continue;
            if (Math.Abs((now - day.Date).TotalDays) <= 7.0) return true;
        }
        return false;
    }

    public static AttendanceSnapshot MergeWorkDiaryPunchTimes(
        AttendanceSnapshot snapshot,
        IReadOnlyDictionary<string, WorkDiaryPunchEntry> diaryTimesByDate)
    {
        if (diaryTimesByDate.Count == 0) return snapshot;

        bool changed = false;
        var updatedDays = new List<AttendanceDay>(snapshot.Days.Count);

        foreach (var day in snapshot.Days)
        {
            if (day.OutDate is not null ||
                !diaryTimesByDate.TryGetValue(day.DateString, out var diary) ||
                diary.OutDate is not { } diaryOut ||
                (day.InDate ?? diary.InDate) is not { } resolvedIn ||
                (diaryOut - resolvedIn).TotalSeconds < -60)
            {
                updatedDays.Add(day);
                continue;
            }

            var finalOut = diaryOut >= resolvedIn ? diaryOut : resolvedIn;
            var updatedOutText = TimeFormatting.TimeOfDay24h(finalOut);
            var updatedTotalText = string.IsNullOrEmpty(day.TotalHoursText) || day.TotalHoursText == "-"
                ? TimeFormatting.Hms(Math.Max(0, (finalOut - resolvedIn).TotalSeconds))
                : day.TotalHoursText;
            var updatedStatus = day.Status.Kind is AttendanceStatusKind.InProgress or AttendanceStatusKind.Partial
                ? AttendanceStatus.Present
                : day.Status;
            var updatedRawStatus = string.IsNullOrEmpty(day.RawStatusText) || day.RawStatusText == "-"
                ? "Present"
                : day.RawStatusText;

            changed = true;
            updatedDays.Add(day with
            {
                OutTimeText = updatedOutText,
                TotalHoursText = updatedTotalText,
                RawStatusText = updatedRawStatus,
                InDate = resolvedIn,
                OutDate = finalOut,
                Status = updatedStatus
            });
        }

        return changed ? snapshot with { Days = updatedDays } : snapshot;
    }

    private static DateTimeOffset? ParseWorkDiaryDateTime(string dateString, string timeText)
    {
        var normalized = CleanWhitespace(timeText).ToUpperInvariant();
        if (string.IsNullOrEmpty(normalized) || normalized == "-") return null;

        var combined = $"{dateString} {normalized}";
        string[] formats =
        [
            "dd-MM-yyyy hh:mm:ss tt",
            "dd-MM-yyyy h:mm:ss tt",
            "dd-MM-yyyy hh:mm tt",
            "dd-MM-yyyy h:mm tt",
            "dd-MM-yyyy HH:mm:ss",
            "dd-MM-yyyy HH:mm"
        ];
        if (DateTime.TryParseExact(
                combined,
                formats,
                CultureInfo.InvariantCulture,
                DateTimeStyles.AllowWhiteSpaces,
                out var dt))
        {
            return new DateTimeOffset(dt.Year, dt.Month, dt.Day, dt.Hour, dt.Minute, dt.Second, IstTime.Offset);
        }

        return null;
    }

    private static string StripNoiseBlocks(string html) =>
        NoiseBlocksRegex().Replace(html, string.Empty);

    private static List<string> ExtractIsolatedTables(string html)
    {
        var matches = TableTokenRegex().Matches(html);
        if (matches.Count == 0) return [];

        var stack = new List<StringBuilder>();
        var completed = new List<string>();
        var cursor = 0;

        foreach (Match match in matches)
        {
            if (match.Index > cursor && stack.Count > 0)
            {
                stack[^1].Append(html, cursor, match.Index - cursor);
            }

            var tag = match.Value;
            if (tag.StartsWith("</table", StringComparison.OrdinalIgnoreCase))
            {
                if (stack.Count > 0)
                {
                    stack[^1].Append(tag);
                    completed.Add(stack[^1].ToString());
                    stack.RemoveAt(stack.Count - 1);
                }
            }
            else
            {
                var sb = new StringBuilder();
                sb.Append(tag);
                stack.Add(sb);
            }

            cursor = match.Index + match.Length;
        }

        while (stack.Count > 0)
        {
            completed.Add(stack[^1].ToString());
            stack.RemoveAt(stack.Count - 1);
        }

        return completed;
    }

    private static List<HtmlTableRow> ExtractRows(string tableHtml)
    {
        var trMatches = TrStartRegex().Matches(tableHtml);
        if (trMatches.Count == 0) return [];

        var rows = new List<HtmlTableRow>(trMatches.Count);
        for (int idx = 0; idx < trMatches.Count; idx++)
        {
            int start = trMatches[idx].Index + trMatches[idx].Length;
            int end = (idx + 1 < trMatches.Count) ? trMatches[idx + 1].Index : tableHtml.Length;
            if (end < start) continue;

            var body = tableHtml.Substring(start, end - start);
            var closeIdx = body.IndexOf("</tr>", StringComparison.OrdinalIgnoreCase);
            if (closeIdx >= 0)
            {
                body = body[..closeIdx];
            }

            long? inlinePunch = null;
            foreach (var tag in ExtractInputTags(body))
            {
                if (string.Equals(tag.Name, "punchInTimeMilliSec", StringComparison.OrdinalIgnoreCase) &&
                    long.TryParse(tag.Value.Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out var ms))
                {
                    inlinePunch = ms;
                    break;
                }
            }

            var cells = ExtractCells(body);
            if (cells.Count > 0)
            {
                rows.Add(new HtmlTableRow(cells, inlinePunch));
            }
        }

        return rows;
    }

    private static List<string> ExtractCells(string rowHtml)
    {
        var matches = CellStartRegex().Matches(rowHtml);
        if (matches.Count == 0) return [];

        var cells = new List<string>(matches.Count);
        for (int idx = 0; idx < matches.Count; idx++)
        {
            int start = matches[idx].Index + matches[idx].Length;
            int end = (idx + 1 < matches.Count) ? matches[idx + 1].Index : rowHtml.Length;
            if (end < start) continue;

            var body = rowHtml.Substring(start, end - start);
            var closeMatch = CellEndRegex().Match(body);
            if (closeMatch.Success)
            {
                body = body[..closeMatch.Index];
            }

            cells.Add(StripTagsAndDecode(body));
        }

        return cells;
    }

    private static List<HtmlInputTag> ExtractInputTags(string html)
    {
        var matches = InputTagRegex().Matches(html);
        var result = new List<HtmlInputTag>(matches.Count);
        foreach (Match match in matches)
        {
            var attrs = match.Groups[1].Value;
            var idVal = ExtractAttribute("id", attrs) ?? string.Empty;
            var nameVal = ExtractAttribute("name", attrs) ?? string.Empty;
            var val = ExtractAttribute("value", attrs) ?? string.Empty;
            result.Add(new HtmlInputTag(idVal, nameVal, DecodeEntities(val)));
        }
        return result;
    }

    private static string? ExtractAttribute(string name, string attributeString)
    {
        var escaped = Regex.Escape(name);
        var pattern = $@"(?:^|\s){escaped}\s*=\s*(?:""([^""]*)""|'([^']*)'|([^\s""'>/]+))";
        var match = Regex.Match(attributeString, pattern, RegexOptions.IgnoreCase);
        if (!match.Success) return null;

        for (int g = 1; g <= 3; g++)
        {
            if (match.Groups[g].Success)
            {
                return match.Groups[g].Value;
            }
        }
        return null;
    }

    private static string StripTagsAndDecode(string html)
    {
        var noTags = AnyTagRegex().Replace(html, " ");
        var decoded = DecodeEntities(noTags);
        return CleanWhitespace(decoded);
    }

    private static string DecodeEntities(string text) => text
        .Replace("&nbsp;", " ", StringComparison.OrdinalIgnoreCase)
        .Replace("&#160;", " ", StringComparison.Ordinal)
        .Replace("&amp;", "&", StringComparison.OrdinalIgnoreCase)
        .Replace("&lt;", "<", StringComparison.OrdinalIgnoreCase)
        .Replace("&gt;", ">", StringComparison.OrdinalIgnoreCase)
        .Replace("&quot;", "\"", StringComparison.OrdinalIgnoreCase)
        .Replace("&#39;", "'", StringComparison.Ordinal)
        .Replace("&apos;", "'", StringComparison.OrdinalIgnoreCase);

    private static string CleanWhitespace(string? text)
    {
        if (string.IsNullOrEmpty(text)) return string.Empty;
        var normalized = text.Replace('\u00A0', ' ');
        var parts = normalized.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        return string.Join(' ', parts);
    }

    private static EmployeeProfile ParseProfile(List<string> tables)
    {
        foreach (var tableHtml in tables)
        {
            var rows = ExtractRows(tableHtml);
            foreach (var row in rows)
            {
                var normalized = row.Cells
                    .Select(c => c.Trim(':', ' ').ToLowerInvariant())
                    .ToList();

                if (!normalized.Contains("employee id")) continue;

                string empId = string.Empty;
                string empName = string.Empty;
                string empCode = string.Empty;

                for (int i = 0; i < normalized.Count; i++)
                {
                    var label = normalized[i];
                    var nextVal = i + 1 < row.Cells.Count ? row.Cells[i + 1] : string.Empty;
                    if (label == "employee id") empId = nextVal;
                    else if (label == "employee name") empName = nextVal;
                    else if (label == "employee code") empCode = nextVal;
                }

                return new EmployeeProfile(empId, empName, empCode);
            }
        }

        return new EmployeeProfile(string.Empty, string.Empty, string.Empty);
    }

    private static List<AttendanceDay> ParseAttendanceRows(
        List<string> tables,
        List<long?> documentPunchInputs,
        DateTimeOffset referenceNow)
    {
        List<HtmlTableRow>? targetRows = null;
        foreach (var tableHtml in tables)
        {
            var rows = ExtractRows(tableHtml);
            bool hasHeader = rows.Any(row =>
            {
                if (row.Cells.Count < 5) return false;
                var lower = row.Cells.Select(c => c.ToLowerInvariant()).ToList();
                return lower.Any(c => c.StartsWith("attendance date", StringComparison.Ordinal)) &&
                       lower.Any(c => c.StartsWith("in time", StringComparison.Ordinal)) &&
                       lower.Any(c => c.StartsWith("out time", StringComparison.Ordinal));
            });

            if (hasHeader)
            {
                targetRows = rows;
                break;
            }
        }

        if (targetRows is null)
        {
            throw new AttendanceParseException(AttendanceParseErrorKind.AttendanceTableNotFound);
        }

        var todayStart = IstTime.StartOfDay(referenceNow);
        var parsed = new List<AttendanceDay>();
        int dataRowIndex = 0;

        foreach (var row in targetRows)
        {
            if (row.Cells.Count < 5) continue;

            var dateText = row.Cells[0];
            if (!IstTime.TryParseDateDdMmYyyy(dateText, out var dayDate))
            {
                continue;
            }

            var inTimeText = row.Cells[1];
            var outTimeText = row.Cells[2];
            var totalHoursText = row.Cells[3];
            var rawStatusText = row.Cells[4];

            long? fallbackMillis = dataRowIndex < documentPunchInputs.Count
                ? documentPunchInputs[dataRowIndex]
                : null;
            long? punchInMillis = row.InlinePunchInMillis ?? fallbackMillis;
            dataRowIndex++;

            DateTimeOffset? parsedInDate = ParseDateTime(dateText, inTimeText)
                ?? (punchInMillis is { } ms ? IstTime.FromUnixMilliseconds(ms) : null);
            DateTimeOffset? parsedOutDate = ParseDateTime(dateText, outTimeText);
            double? reportedDuration = TimeFormatting.ParseHmsDuration(totalHoursText);

            bool isToday = dayDate == todayStart;
            var status = ClassifyStatus(
                inTimeText,
                outTimeText,
                rawStatusText,
                parsedInDate,
                parsedOutDate,
                isToday);

            parsed.Add(new AttendanceDay(
                DateString: dateText,
                Date: dayDate,
                InTimeText: inTimeText,
                OutTimeText: outTimeText,
                TotalHoursText: totalHoursText,
                RawStatusText: rawStatusText,
                InDate: parsedInDate,
                OutDate: parsedOutDate,
                ReportedDurationSeconds: reportedDuration,
                PunchInMillis: punchInMillis,
                Status: status));
        }

        parsed.Sort((a, b) => b.Date.CompareTo(a.Date));
        return parsed;
    }

    private static DateTimeOffset? ParseDateTime(string dateString, string timeString)
    {
        var trimmed = timeString.Trim();
        if (string.IsNullOrEmpty(trimmed) || trimmed == "-" || !TimePatternRegex().IsMatch(trimmed))
        {
            return null;
        }

        var combined = $"{dateString} {trimmed}";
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
        string inTimeText,
        string outTimeText,
        string rawStatusText,
        DateTimeOffset? inDate,
        DateTimeOffset? outDate,
        bool isToday)
    {
        var inLower = inTimeText.ToLowerInvariant();
        var outLower = outTimeText.ToLowerInvariant();
        var statusLower = rawStatusText.ToLowerInvariant();

        if (inLower == "sunday" || statusLower == "sunday") return AttendanceStatus.Sunday;
        if (inLower == "holiday" || statusLower == "holiday") return AttendanceStatus.Holiday;
        if (statusLower == "present") return AttendanceStatus.Present;
        if (statusLower == "absent" || (inLower == "absent" && outLower == "absent")) return AttendanceStatus.Absent;
        if (inLower == "absent") return AttendanceStatus.Absent;

        if (inDate is not null && outDate is null && (string.IsNullOrEmpty(statusLower) || statusLower == "-"))
        {
            return isToday ? AttendanceStatus.InProgress : AttendanceStatus.Partial;
        }

        if (inDate is not null && outDate is not null && (string.IsNullOrEmpty(statusLower) || statusLower == "-"))
        {
            return AttendanceStatus.Partial;
        }

        if (!string.IsNullOrEmpty(rawStatusText) && rawStatusText != "-")
        {
            return AttendanceStatus.Other(rawStatusText);
        }

        return AttendanceStatus.Partial;
    }
}
