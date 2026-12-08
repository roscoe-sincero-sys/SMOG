using System.Globalization;
using System.Net;
using System.Net.Mail;
using System.Text;
using Microsoft.Extensions.Options;
using Smog.Web.Data;
using Smog.Web.Infrastructure.Security;
using Smog.Web.Models;

namespace Smog.Web.Infrastructure.Auditing;

/// <summary>Configuration section "Security:Alerts".</summary>
public sealed class SecurityAlertOptions
{
    public bool Enabled { get; set; } = true;

    /// <summary>How often the audit trail is checked.</summary>
    public int IntervalMinutes { get; set; } = 15;

    /// <summary>Window the unusual-activity rules look back over (their thresholds count events within it).</summary>
    public int LookbackHours { get; set; } = 24;

    /// <summary>Lowest severity that raises an alert: "high" (default) or "medium".</summary>
    public string MinimumSeverity { get; set; } = "high";

    /// <summary>E-mail addresses that receive alerts, e.g. the security operations mailbox. Empty = application log only.</summary>
    public string[] Recipients { get; set; } = [];

    /// <summary>Alert when audit events have not reached the database for this long.</summary>
    public int AuditWriteFailureMinutes { get; set; } = 5;

    /// <summary>Alert when the application's clock and the database server's differ by more than this.</summary>
    public int ClockSkewAlertMs { get; set; } = 5000;
}

/// <summary>Delivers security alerts. Every alert is written to the application log; it is also e-mailed when
/// recipients and an SMTP relay are configured.</summary>
public interface ISecurityAlertNotifier
{
    Task NotifyAsync(IReadOnlyList<UnusualActivityFinding> findings, CancellationToken cancellationToken);
}

public sealed class SecurityAlertNotifier(IOptions<SmtpOptions> smtp, IOptions<SecurityAlertOptions> options, IConfiguration configuration,
    ILogger<SecurityAlertNotifier> logger) : ISecurityAlertNotifier
{
    public async Task NotifyAsync(IReadOnlyList<UnusualActivityFinding> findings, CancellationToken cancellationToken)
    {
        foreach (var f in findings)
        {
            logger.LogWarning("SECURITY ALERT {FindingType} ({Severity}): user {UserName}, IP {IpAddress}, {EventCount} event(s) between {FirstUtc:o} and {LastUtc:o} UTC. {Detail}",
                f.FindingType, f.Severity, Plain(f.UserName), Plain(f.IpAddress), f.EventCount, f.FirstUtc, f.LastUtc, f.Detail);
        }

        var o = options.Value;
        var s = smtp.Value;
        if (o.Recipients.Length == 0 || string.IsNullOrWhiteSpace(s.Host) || string.IsNullOrWhiteSpace(s.From)) return;

        var environment = configuration["Branding:EnvironmentLabel"];
        var body = new StringBuilder()
            .AppendLine(CultureInfo.InvariantCulture, $"The SMOG audit trail shows {findings.Count} new pattern(s) that need review{(string.IsNullOrWhiteSpace(environment) ? "" : $" ({environment})")}.")
            .AppendLine("Open Audit Log > Unusual activity in SMOG for the full detail.")
            .AppendLine();
        foreach (var f in findings)
        {
            body.AppendLine(CultureInfo.InvariantCulture, $"- {f.FindingType} ({f.Severity}): {f.Detail}")
                .AppendLine(CultureInfo.InvariantCulture, $"  User: {Plain(f.UserName) ?? "(none)"}   IP: {Plain(f.IpAddress) ?? "(various)"}   Events: {f.EventCount}")
                .AppendLine(CultureInfo.InvariantCulture, $"  From {f.FirstUtc:yyyy-MM-dd HH:mm} to {f.LastUtc:yyyy-MM-dd HH:mm} UTC")
                .AppendLine();
        }

        using var message = new MailMessage
        {
            From = new MailAddress(s.From, s.FromName),
            Subject = $"SMOG security alert: {findings.Count} new finding(s)",
            Body = body.ToString(),
            IsBodyHtml = false,
        };
        foreach (var r in o.Recipients) message.To.Add(r);

        using var client = new SmtpClient(s.Host, s.Port) { EnableSsl = s.EnableSsl };
        if (!string.IsNullOrEmpty(s.UserName)) client.Credentials = new NetworkCredential(s.UserName, s.Password);
        await client.SendMailAsync(message, cancellationToken);
    }

    /// <summary>User names and IPs in the audit trail are whatever a client sent. Strip control characters so a crafted
    /// value cannot forge extra lines in the log or the e-mail.</summary>
    private static string? Plain(string? value) =>
        value is null ? null : new string(value.Where(c => !char.IsControl(c)).Take(200).ToArray());
}

/// <summary>
/// Checks the audit trail on a schedule (logs.uspGetUnusualActivity, the same rules as the Audit Log page) and raises an
/// alert for each finding at or above the configured severity that has new events since it was last reported. Run it on
/// one instance only when the application is scaled out (Security:Alerts:Enabled = false on the others).
/// It also watches the audit trail itself:
/// <list type="bullet">
/// <item>this instance's writer, in memory, so a database outage that stops audit writes is e-mailed even though the
/// database cannot be read (the e-mail goes straight to the SMTP relay);</item>
/// <item>every instance's heartbeat, sequence and clock (logs.uspGetAuditHealth).</item>
/// </list>
/// Each run is itself recorded as a SERVICE_JOB event, because it reads the audit trail.
/// </summary>
public sealed class SecurityAlertService(IServiceScopeFactory scopes, ISecurityAlertNotifier notifier, IOptions<SecurityAlertOptions> options,
    ActivityWriterService writer, ActivityQueue queue, ILogger<SecurityAlertService> logger) : BackgroundService
{
    private readonly Dictionary<string, DateTime> _lastReported = [];
    private readonly Dictionary<string, DateTime> _reportedHealth = [];
    private long _lastLostTotal;

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        var o = options.Value;
        if (!o.Enabled)
        {
            logger.LogWarning("Security alerts are disabled (Security:Alerts:Enabled = false).");
            return;
        }
        if (o.Recipients.Length == 0)
            logger.LogWarning("Security alerts have no recipients (Security:Alerts:Recipients); findings go to the application log only.");

        var interval = TimeSpan.FromMinutes(Math.Max(1, o.IntervalMinutes));
        // On start, report only activity from the last interval, so a restart does not repeat a day of alerts.
        var watermark = DateTime.UtcNow - interval;

        try
        {
            await Task.Delay(TimeSpan.FromSeconds(30), stoppingToken); // let the application finish starting
            using var timer = new PeriodicTimer(interval);
            do
            {
                watermark = await CheckAsync(o, watermark, stoppingToken);
            }
            while (await timer.WaitForNextTickAsync(stoppingToken));
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
        {
            // shutting down
        }
    }

    private async Task<DateTime> CheckAsync(SecurityAlertOptions o, DateTime watermark, CancellationToken ct)
    {
        var run = new ActivityEvent
        {
            EventType = ActivityTypes.ServiceJob, ActorType = ActorTypes.Service, UserName = "system:security-alerts",
            RouteTemplate = "SecurityAlertService/Check", EntityType = "AUDIT_LOG", CorrelationId = Guid.NewGuid().ToString("N"),
            Classified = true,
        };
        var stopwatch = System.Diagnostics.Stopwatch.StartNew();
        var alerted = 0;

        // 1. This instance's audit writer. Needs no database, so it reports an outage the database checks cannot see.
        try
        {
            var writerFindings = WriterFindings(o);
            if (writerFindings.Count > 0)
            {
                await notifier.NotifyAsync(writerFindings, ct);
                alerted += writerFindings.Count;
            }
        }
        catch (Exception ex) when (!ct.IsCancellationRequested)
        {
            logger.LogError(ex, "Could not send the audit-writer alert.");
        }

        // 2. The audit trail: unusual activity, and the health of every instance's audit writer.
        try
        {
            using var scope = scopes.CreateScope();
            var audit = scope.ServiceProvider.GetRequiredService<AuditRepository>();
            var since = DateTime.UtcNow.AddHours(-Math.Max(1, o.LookbackHours));
            var findings = await audit.GetUnusualActivityForAlertsAsync(since, ct);
            var health = AuditHealthRow.ToFindings(await audit.GetAuditHealthForAlertsAsync(ct), since, o.ClockSkewAlertMs)
                .Where(f => f.UserName?.Contains(queue.InstanceId[..8], StringComparison.Ordinal) != true || f.FindingType != "AUDIT_HEARTBEAT_MISSING")
                .ToList();

            var minimum = Rank(o.MinimumSeverity);
            var fresh = findings
                .Where(f => Rank(f.Severity) >= minimum)
                .Where(f => f.LastUtc > (_lastReported.TryGetValue(Key(f), out var last) ? last : watermark))
                .ToList();
            // Health findings are reported once per instance and count, however long the condition lasts.
            var freshHealth = health.Where(f => !_reportedHealth.ContainsKey(HealthKey(f))).ToList();

            if (fresh.Count + freshHealth.Count > 0)
            {
                await notifier.NotifyAsync([.. freshHealth, .. fresh], ct);
                foreach (var f in fresh) _lastReported[Key(f)] = f.LastUtc;
                foreach (var f in freshHealth) _reportedHealth[HealthKey(f)] = DateTime.UtcNow;
                alerted += fresh.Count + freshHealth.Count;
            }

            var cutoff = DateTime.UtcNow.AddHours(-Math.Max(1, o.LookbackHours));
            foreach (var stale in _lastReported.Where(kv => kv.Value < cutoff).Select(kv => kv.Key).ToList()) _lastReported.Remove(stale);
            foreach (var stale in _reportedHealth.Where(kv => kv.Value < cutoff.AddDays(-7)).Select(kv => kv.Key).ToList()) _reportedHealth.Remove(stale);

            run.Outcome = ActivityOutcomes.Success;
            run.ResultCount = findings.Count + health.Count;
            run.Details = $"Checked unusual activity and audit health: {findings.Count + health.Count} finding(s), {alerted} alerted";
        }
        catch (Exception ex) when (!ct.IsCancellationRequested)
        {
            logger.LogError(ex, "The security alert check failed; it will run again in {Minutes} minute(s).", o.IntervalMinutes);
            run.Outcome = ActivityOutcomes.Failure;
            run.ReasonCode = "CHECK_FAILED";
            run.Details = $"Unusual-activity check failed ({ex.GetType().Name}); {alerted} alerted";
        }

        run.DurationMs = (int)stopwatch.ElapsedMilliseconds;
        queue.Enqueue(run);
        return watermark;
    }

    /// <summary>Alerts from this instance's writer: writes failing for longer than the threshold (once per outage), and
    /// events lost since the last check.</summary>
    private List<UnusualActivityFinding> WriterFindings(SecurityAlertOptions o)
    {
        var h = writer.GetHealth();
        var now = DateTime.UtcNow;
        var findings = new List<UnusualActivityFinding>();
        var who = $"instance {queue.InstanceId[..8]} on {queue.HostName}";

        if (h.FailingSinceUtc is { } since && now - since >= TimeSpan.FromMinutes(Math.Max(1, o.AuditWriteFailureMinutes))
            && !_reportedHealth.ContainsKey($"AUDIT_WRITE_FAILING|{since:O}"))
        {
            findings.Add(new UnusualActivityFinding
            {
                FindingType = "AUDIT_WRITE_FAILING", Severity = "high", UserName = who, EventCount = (int)Math.Min(h.FailedBatches, int.MaxValue),
                FirstUtc = since, LastUtc = now,
                Detail = $"Audit logging: events have not reached the database since {since:yyyy-MM-dd HH:mm} UTC. {h.Spooled} spooled to disk " +
                         $"({h.SpoolFiles} file(s)), {h.Backlog} waiting. They are written when the database is back.",
            });
            _reportedHealth[$"AUDIT_WRITE_FAILING|{since:O}"] = now;
        }

        if (h.LostTotal > _lastLostTotal)
        {
            findings.Add(new UnusualActivityFinding
            {
                FindingType = "AUDIT_EVENTS_LOST", Severity = "high", UserName = who, EventCount = (int)Math.Min(h.LostTotal - _lastLostTotal, int.MaxValue),
                FirstUtc = now, LastUtc = now,
                Detail = $"Audit logging: {h.LostTotal - _lastLostTotal} event(s) could not be recorded (queue full and spool unavailable).",
            });
            _lastLostTotal = h.LostTotal;
        }
        return findings;
    }

    private static string HealthKey(UnusualActivityFinding f) => $"{f.FindingType}|{f.UserName}|{f.EventCount}";

    private static string Key(UnusualActivityFinding f) => $"{f.FindingType}|{f.UserName}|{f.IpAddress}";

    private static int Rank(string? severity) => severity?.ToLowerInvariant() switch
    {
        "high" => 2,
        "medium" => 1,
        _ => 0,
    };
}
