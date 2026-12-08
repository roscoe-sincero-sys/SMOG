using System.ComponentModel.DataAnnotations;
using Smog.Web.Infrastructure.Web;

namespace Smog.Web.Models;

public sealed record WorkflowPause(WorkflowEvent Start, WorkflowEvent? End, int Days);

public sealed record WorkflowTiming(DateTime? ReceivedDate, DateTime? IssuedDate, DateTime? StoppedDate,
    WorkflowEvent? Stop, int PausedDays, int? TurnaroundDays, IReadOnlyList<WorkflowPause> Pauses, DateTime AsOfDate)
{
    public static bool IsIssuedTerm(string statusCode) => statusCode is "ISS" or "EXPIRED" or "TERMINATED" or "REPLACED";
    public static bool IsComplete(string statusCode) => IsIssuedTerm(statusCode) || statusCode is "DENIED" or "WITHDRAWN";

    public static WorkflowTiming Calculate(string statusCode, DateTime? receivedDate, IReadOnlyList<WorkflowEvent> history,
        DateTime nowUtc, bool measureTurnaround = true)
    {
        var today = Fmt.ToEastern(nowUtc).Date;
        var received = receivedDate?.Date;
        var pauses = new List<WorkflowPause>();
        WorkflowEvent? start = null;
        WorkflowEvent? stop = null;
        DateTime? issued = null;

        foreach (var entry in history.OrderBy(e => e.OccurredUtc).ThenBy(e => e.WorkflowEventId))
        {
            if (entry.ActionCode == "PAUSE")
            {
                start = entry;
                continue;
            }

            if (entry.ActionCode == "STOP") stop = entry;
            if (entry is { ActionCode: "STEP", ToStatusCode: "ISS", FromStatusCode: not null })
                issued = Fmt.ToEastern(entry.OccurredUtc).Date;

            if (start is not null && entry.ActionCode is ("RESTART" or "STOP"))
            {
                pauses.Add(new WorkflowPause(start, entry, CountDays(start, Fmt.ToEastern(entry.OccurredUtc).Date)));
                start = null;
            }
        }

        if (start is not null) pauses.Add(new WorkflowPause(start, null, CountDays(start, today)));
        DateTime? stopped = stop is null ? null : Fmt.ToEastern(stop.OccurredUtc).Date;
        DateTime? through = IsIssuedTerm(statusCode) ? issued : IsComplete(statusCode) ? null : today;
        if (!measureTurnaround) through = null;
        if (received is not DateTime firstDay || through is not DateTime lastDay || firstDay > lastDay)
            return new WorkflowTiming(received, issued, stopped, stop, pauses.Sum(p => p.Days), null, pauses, today);

        var pausedDays = pauses.Sum(period =>
        {
            var before = period.End is null ? lastDay : Fmt.ToEastern(period.End.OccurredUtc).Date;
            return CountDays(period.Start, before < lastDay ? before : lastDay, firstDay);
        });
        return new WorkflowTiming(received, issued, stopped, stop, pausedDays, (lastDay - firstDay).Days - pausedDays, pauses, today);
    }

    private static int CountDays(WorkflowEvent start, DateTime end, DateTime? from = null)
    {
        var started = Fmt.ToEastern(start.OccurredUtc).Date;
        return Math.Max(0, (end - (from is DateTime firstDay && firstDay > started ? firstDay : started)).Days);
    }
}

public sealed class WorkflowChangeForm
{
    [Required, RegularExpression("^(PAUSE|RESTART|WITHDRAW|DENY)$", ErrorMessage = "Choose a workflow action.")]
    public string Action { get; set; } = "";

    [Required, StringLength(10)]
    public string ExpectedStatusCode { get; set; } = "";

    public bool ExpectedPaused { get; set; }

    [StringLength(1000, ErrorMessage = "Enter a reason with at most 1,000 characters.")]
    public string? Reason { get; set; }

    public string SuccessMessage => Action switch
    {
        "PAUSE" => "Application paused.",
        "RESTART" => "Application restarted.",
        "WITHDRAW" => "Application withdrawn.",
        _ => "Application denied.",
    };
}

public sealed record WorkflowPanelModel(string ControllerName, int RecordId, string StatusCode, bool IsPaused,
    bool CanUpdate, bool CanApprove, WorkflowTiming Timing, bool ShowTurnaround = true);

public sealed record PauseHistoryModel(string RecordName, string RecordNumber, string BackUrl, WorkflowTiming Timing);
