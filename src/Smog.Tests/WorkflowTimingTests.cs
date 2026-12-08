using Smog.Web.Models;

namespace Smog.Tests;

public class WorkflowTimingTests
{
    [Fact]
    public void CurrentTurnaroundExcludesCompletedAndOpenPauses()
    {
        var history = new[]
        {
            Entry("PAUSE", 9),
            Entry("RESTART", 6),
            Entry("PAUSE", 4),
        };
        var timing = WorkflowTiming.Calculate("REV", At(1).Date, history, At(12));

        Assert.Equal(5, timing.PausedDays);
        Assert.Equal(6, timing.TurnaroundDays);
        Assert.Equal(2, timing.Pauses.Count);
        Assert.Null(timing.Pauses[1].End);
    }

    [Fact]
    public void IssuanceUsesEasternIssueDateAndStopsTheClock()
    {
        var issue = new WorkflowEvent
        {
            ActionCode = "STEP", FromStatusCode = "APPR", ToStatusCode = "ISS",
            OccurredUtc = new DateTime(2026, 11, 11, 2, 0, 0, DateTimeKind.Utc),
        };
        var timing = WorkflowTiming.Calculate("ISS", At(1).Date, [Entry("PAUSE", 2), Entry("RESTART", 5), issue], At(25));

        Assert.Equal(At(10).Date, timing.IssuedDate);
        Assert.Equal(3, timing.PausedDays);
        Assert.Equal(6, timing.TurnaroundDays);
    }

    [Fact]
    public void DenialEndsAnOpenPauseWithoutARestartOrTurnaround()
    {
        var denial = Entry("STOP", 9, "DENIED");
        var timing = WorkflowTiming.Calculate("DENIED", At(1).Date, [Entry("PAUSE", 5), denial], At(25));

        Assert.Equal(At(9).Date, timing.StoppedDate);
        Assert.Equal(4, timing.PausedDays);
        Assert.Same(denial, Assert.Single(timing.Pauses).End);
        Assert.Null(timing.Stop?.Comment);
        Assert.Null(timing.TurnaroundDays);
    }

    [Fact]
    public void OnlyPauseDaysWithinTheTurnaroundWindowAreSubtracted()
    {
        var timing = WorkflowTiming.Calculate("SUB", At(5).Date,
            [Entry("PAUSE", 2), Entry("RESTART", 7)], At(9));

        Assert.Equal(5, Assert.Single(timing.Pauses).Days);
        Assert.Equal(2, timing.PausedDays);
        Assert.Equal(2, timing.TurnaroundDays);
    }

    [Fact]
    public void ImportedIssuedRecordDoesNotInferIssuanceFromRecordCreation()
    {
        var timing = WorkflowTiming.Calculate("ISS", At(1).Date, [Entry("STEP", 5, "ISS")], At(25));

        Assert.Null(timing.IssuedDate);
        Assert.Null(timing.TurnaroundDays);
    }

    private static DateTime At(int day) => new(2026, 11, day, 17, 0, 0, DateTimeKind.Utc);

    private static WorkflowEvent Entry(string action, int day, string status = "REV") =>
        new() { ActionCode = action, ToStatusCode = status, OccurredUtc = At(day) };
}
