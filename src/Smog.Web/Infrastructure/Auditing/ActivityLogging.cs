using System.Diagnostics;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;
using System.Threading.Channels;
using Dapper;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.Extensions.Options;
using Smog.Web.Infrastructure.Data;
using Smog.Web.Infrastructure.Security;
using Smog.Web.Infrastructure.Web;

namespace Smog.Web.Infrastructure.Auditing;

/// <summary>Event types recorded in logs.userActivity.</summary>
public static class ActivityTypes
{
    public const string LoginPasswordOk = "LOGIN_PASSWORD_OK";
    public const string LoginPasswordFailed = "LOGIN_PASSWORD_FAILED";
    public const string LoginLockedOut = "LOGIN_LOCKED_OUT";
    public const string OtpSent = "OTP_SENT";
    public const string OtpVerified = "OTP_VERIFIED";
    public const string OtpFailed = "OTP_FAILED";
    public const string Logout = "LOGOUT";
    public const string SessionWarning = "SESSION_WARNING";
    public const string SessionExtended = "SESSION_EXTENDED";
    public const string SessionEnded = "SESSION_ENDED";
    public const string PasswordChange = "PASSWORD_CHANGE";
    public const string PasswordResetRequested = "PASSWORD_RESET_REQUESTED";
    public const string PasswordResetCodeSent = "PASSWORD_RESET_CODE_SENT";
    public const string PasswordReset = "PASSWORD_RESET";
    public const string PageView = "PAGE_VIEW";
    public const string ApiRequest = "API_REQUEST";
    public const string Search = "SEARCH";
    public const string Create = "CREATE";
    public const string Update = "UPDATE";
    public const string StatusChange = "STATUS_CHANGE";
    public const string PiiReveal = "PII_REVEAL";
    public const string AccessDenied = "ACCESS_DENIED";
    public const string RateLimited = "RATE_LIMITED";
    public const string UserAdmin = "USER_ADMIN";
    public const string RoleAdmin = "ROLE_ADMIN";
    public const string Delete = "DELETE";
    public const string Request = "REQUEST";

    // Service events: written by the application itself, actor type SERVICE.
    public const string ServiceJob = "SERVICE_JOB";
    public const string AuditWriterStarted = "AUDIT_WRITER_STARTED";
    public const string AuditWriterStopped = "AUDIT_WRITER_STOPPED";
    public const string AuditHeartbeat = "AUDIT_HEARTBEAT";
    public const string AuditGap = "AUDIT_GAP";
}

public static class ActivityOutcomes
{
    public const string Success = "SUCCESS";
    public const string Failure = "FAILURE";
    public const string Denied = "DENIED";
}

public static class ActorTypes
{
    public const string User = "USER";
    public const string Anonymous = "ANONYMOUS";
    public const string Service = "SERVICE";
}

/// <summary>What a response disclosed of a Social Security number.</summary>
public static class Disclosures
{
    /// <summary>The whole value was sent to the client.</summary>
    public const string Full = "FULL";

    /// <summary>Only the last four digits were sent.</summary>
    public const string Masked = "MASKED";

    /// <summary>The request asked for the value and was refused.</summary>
    public const string None = "NONE";
}

/// <summary>Stable reason codes, so investigators can filter outcomes without reading request content.</summary>
public static class ReasonCodes
{
    public const string UnknownUser = "UNKNOWN_USER";
    public const string AccountDisabled = "ACCOUNT_DISABLED";
    public const string NoPassword = "NO_PASSWORD";
    public const string WrongPassword = "WRONG_PASSWORD";
    public const string LockedOut = "LOCKED_OUT";
    public const string LockedNow = "LOCKED_NOW";
    public const string WrongCode = "WRONG_CODE";
    public const string CodeLimit = "CODE_LIMIT";
    public const string PolicyDenied = "POLICY_DENIED";
    public const string RoleNotPermitted = "ROLE_NOT_PERMITTED";
    public const string NotFound = "NOT_FOUND";
    public const string Conflict = "CONFLICT";
    public const string BusinessRule = "BUSINESS_RULE";
    public const string QuotaExceeded = "QUOTA_EXCEEDED";
    public const string RateLimit = "RATE_LIMIT";
    public const string IdleTimeout = "IDLE_TIMEOUT";
    public const string CurrentPasswordWrong = "CURRENT_PASSWORD_WRONG";
    public const string SsnChanged = "SSN_CHANGED";
    public const string Escalation = "ESCALATION_REFUSED";
    public const string EventsLost = "EVENTS_LOST";
    public const string DelayedWrite = "DELAYED_WRITE";
}

/// <summary>Configuration section "Auditing".</summary>
public sealed class AuditOptions
{
    /// <summary>Folder for events that could not be written to the database. Default: App_Data/audit-spool under the
    /// content root (not served). Files are encrypted and authenticated with ASP.NET Core data protection.</summary>
    public string? SpoolPath { get; set; }

    /// <summary>Events held in memory before new ones are counted as lost.</summary>
    public int QueueCapacity { get; set; } = 50_000;

    /// <summary>How often each instance records an AUDIT_HEARTBEAT.</summary>
    public int HeartbeatMinutes { get; set; } = 5;
}

/// <summary>
/// One user interaction or service event. Serialized to the JSON payload logs.uspInsertUserActivityBatch shreds.
/// Field list (schema version 3): event id and type, occurrence time (ingestion time is the row's createdDateUtc),
/// environment, host, instance and sequence, operation (route), outcome and reason code, actor id and type, target type
/// and id, session reference, request correlation id, client and proxy addresses, disclosure category and result count.
/// </summary>
public sealed class ActivityEvent
{
    public const byte CurrentSchemaVersion = 3;

    public Guid EventId { get; set; } = Guid.NewGuid();
    public byte SchemaVersion { get; set; } = CurrentSchemaVersion;
    public DateTime OccurredUtc { get; set; } = DateTime.UtcNow;
    public int? AppUserId { get; set; }
    public string? UserName { get; set; }
    public string? ActorType { get; set; }

    /// <summary>Non-secret session reference (<see cref="ActivityHttpContextExtensions.SessionRef"/>), never the token.</summary>
    public string? SessionId { get; set; }

    public string EventType { get; set; } = ActivityTypes.Request;
    public string? HttpMethod { get; set; }
    public string? RequestPath { get; set; }
    public string? RouteTemplate { get; set; }
    public string? EntityType { get; set; }
    public string? EntityKey { get; set; }
    public int? StatusCode { get; set; }
    public int? DurationMs { get; set; }
    public string? IpAddress { get; set; }
    public string? ProxyIpAddress { get; set; }
    public string? UserAgent { get; set; }
    public string? Outcome { get; set; }
    public string? ReasonCode { get; set; }
    public string? Disclosure { get; set; }
    public int? ResultCount { get; set; }
    public string? Details { get; set; }

    /// <summary>W3C trace id of the request, issued by this server: shown on error pages, sent as X-Request-Id and present
    /// in the application log, so the four match.</summary>
    public string? CorrelationId { get; set; }

    public string? EnvironmentName { get; set; }
    public string? HostName { get; set; }
    public string? InstanceId { get; set; }
    public long SequenceNumber { get; set; }

    /// <summary>True once a controller has classified the request, so the middleware keeps its event type.</summary>
    [JsonIgnore] public bool Classified { get; set; }
}

/// <summary>
/// Makes text safe to store in the audit trail. Every free-text value an event carries (details with search terms, user
/// names, paths, user agents) passes through here: control characters are removed so a value cannot forge a line or an
/// event in any log viewer or export; anything shaped like a full Social Security number (nine digits, with or without
/// separators) is replaced; and the value is cut to the column width.
/// </summary>
public static partial class AuditText
{
    public const string Redacted = "[redacted]";

    [GeneratedRegex(@"(?<!\d)\d{3}[-\s.]?\d{2}[-\s.]?\d{4}(?!\d)", RegexOptions.CultureInvariant)]
    private static partial Regex SsnShaped();

    public static string? Clean(string? value, int maxLength)
    {
        if (string.IsNullOrEmpty(value)) return value;
        var sb = new StringBuilder(Math.Min(value.Length, maxLength + 16));
        foreach (var c in value)
        {
            if (char.IsControl(c) || (int)c is 0x2028 or 0x2029) sb.Append(' ');
            else sb.Append(c);
        }
        var cleaned = SsnShaped().Replace(sb.ToString(), Redacted);
        return cleaned.Length <= maxLength ? cleaned : cleaned[..maxLength];
    }
}

/// <summary>
/// Pseudonymous stand-in for a user name that matches no account. A mistyped name is often a password typed into the
/// wrong box, so it is never stored as typed. A keyed hash keeps it countable: the spraying and distributed-failure
/// rules still see repeated attempts on the same name.
/// </summary>
public sealed class AuditPseudonyms
{
    private readonly byte[] _key;

    public AuditPseudonyms(IConfiguration configuration)
    {
        var secret = Convert.FromBase64String(configuration["Security:OtpHmacKey"] ?? "");
        _key = HMACSHA256.HashData(secret, "smog-audit-unknown-user-name"u8); // a key of its own, derived from the code key
    }

    public string UnknownUserName(string typed) =>
        "unknown:" + Convert.ToHexString(HMACSHA256.HashData(_key, Encoding.UTF8.GetBytes(typed.Trim().ToUpperInvariant())))[..12].ToLowerInvariant();
}

/// <summary>
/// Bounded in-memory queue between requests and the background writer, so auditing never slows a page down. Every event
/// is stamped here with the process's instance id and the next number in its sequence, so a missing event leaves a gap
/// that logs.uspGetAuditHealth can see. An event that does not fit is counted as lost and reported as AUDIT_GAP.
/// </summary>
public sealed class ActivityQueue
{
    private readonly Channel<ActivityEvent> _channel;
    private readonly Lock _lostLock = new();
    private long _sequence;
    private long _lostPending;
    private long _lostTotal;
    private DateTime _lostFirstUtc;
    private DateTime _lostLastUtc;

    public ActivityQueue(IHostEnvironment environment, IOptions<AuditOptions> options)
    {
        _channel = Channel.CreateBounded<ActivityEvent>(new BoundedChannelOptions(Math.Max(1_000, options.Value.QueueCapacity))
        {
            SingleReader = true, FullMode = BoundedChannelFullMode.Wait,
        });
        EnvironmentName = environment.EnvironmentName;
    }

    /// <summary>Random id of this process, new at every start.</summary>
    public string InstanceId { get; } = Convert.ToHexString(RandomNumberGenerator.GetBytes(8)).ToLowerInvariant();
    public string EnvironmentName { get; }
    public string HostName { get; } = Environment.MachineName;

    public ChannelReader<ActivityEvent> Reader => _channel.Reader;
    public long LostTotal => Interlocked.Read(ref _lostTotal);

    public void Enqueue(ActivityEvent activity)
    {
        Stamp(activity);
        if (!_channel.Writer.TryWrite(activity)) RecordLost(1);
    }

    /// <summary>Gives an event its instance, sequence number and source without queueing it (the writer's own events).</summary>
    public ActivityEvent Stamp(ActivityEvent activity)
    {
        activity.InstanceId = InstanceId;
        activity.EnvironmentName ??= EnvironmentName;
        activity.HostName ??= HostName;
        activity.SequenceNumber = Interlocked.Increment(ref _sequence);
        return activity;
    }

    public void RecordLost(long count)
    {
        lock (_lostLock)
        {
            var now = DateTime.UtcNow;
            if (_lostPending == 0) _lostFirstUtc = now;
            _lostLastUtc = now;
            _lostPending += count;
            _lostTotal += count;
        }
    }

    /// <summary>Losses since the last call, for the AUDIT_GAP event.</summary>
    public (long Count, DateTime FirstUtc, DateTime LastUtc)? TakeLost()
    {
        lock (_lostLock)
        {
            if (_lostPending == 0) return null;
            var result = (_lostPending, _lostFirstUtc, _lostLastUtc);
            _lostPending = 0;
            return result;
        }
    }
}

/// <summary>State of the audit writer, read by the security-alert job (which can alert by e-mail when the database is down).</summary>
public sealed record AuditWriterHealth(DateTime? LastSuccessUtc, DateTime? FailingSinceUtc, long FailedBatches, long Written,
    long Spooled, int SpoolFiles, int Backlog, long LostTotal);

/// <summary>
/// Writes queued events to logs.uspInsertUserActivityBatch in batches (every two seconds or 200 events).
/// <list type="bullet">
/// <item>A failed write is retried with back-off (2 s doubling to 60 s), never in a tight loop.</item>
/// <item>While the database cannot be written, queued events are moved to an encrypted spool on disk, so a database outage
/// or a shutdown during one loses nothing; the spool is replayed once writes succeed again.</item>
/// <item>The procedure skips event ids it already holds, so a retry after a lost acknowledgement or a replay never
/// records an event twice.</item>
/// <item>The writer records AUDIT_WRITER_STARTED, an AUDIT_HEARTBEAT every few minutes (whose timestamp, compared with
/// the database's own, measures clock drift), AUDIT_GAP when events were lost, and AUDIT_WRITER_STOPPED.</item>
/// </list>
/// What can still be lost: events queued in memory when the process is killed (at most a few seconds' worth); the
/// sequence numbers and the missing AUDIT_WRITER_STOPPED make that visible.
/// </summary>
public sealed class ActivityWriterService : BackgroundService
{
    private const int MaxBatch = 200;
    private const int MaxPending = 50_000;
    private const string SpoolExtension = ".audit";
    private static readonly TimeSpan MinBackoff = TimeSpan.FromSeconds(2);
    private static readonly TimeSpan MaxBackoff = TimeSpan.FromSeconds(60);
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);

    private readonly ActivityQueue _queue;
    private readonly IServiceScopeFactory _scopes;
    private readonly ILogger<ActivityWriterService> _logger;
    private readonly IDataProtector _spoolProtector;
    private readonly TimeSpan _heartbeatInterval;
    private readonly List<ActivityEvent> _pending = [];
    private long _written, _spooled, _failedBatches, _spoolCounter;
    private DateTime? _lastSuccessUtc, _failingSinceUtc;
    private int _pendingCount;

    public ActivityWriterService(ActivityQueue queue, IServiceScopeFactory scopes, IOptions<AuditOptions> options, IHostEnvironment environment,
        IDataProtectionProvider dataProtection, ILogger<ActivityWriterService> logger)
    {
        _queue = queue;
        _scopes = scopes;
        _logger = logger;
        _spoolProtector = dataProtection.CreateProtector("Smog.AuditSpool.v1");
        _heartbeatInterval = TimeSpan.FromMinutes(Math.Max(1, options.Value.HeartbeatMinutes));
        SpoolPath = string.IsNullOrWhiteSpace(options.Value.SpoolPath)
            ? Path.Combine(environment.ContentRootPath, "App_Data", "audit-spool")
            : options.Value.SpoolPath;
    }

    public string SpoolPath { get; }

    public AuditWriterHealth GetHealth() => new(_lastSuccessUtc, _failingSinceUtc, Interlocked.Read(ref _failedBatches),
        Interlocked.Read(ref _written), Interlocked.Read(ref _spooled), CountSpoolFiles(),
        Volatile.Read(ref _pendingCount) + (_queue.Reader.CanCount ? _queue.Reader.Count : 0), _queue.LostTotal);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        _queue.Enqueue(ServiceEvent(ActivityTypes.AuditWriterStarted, $"Audit writer started; {CountSpoolFiles()} spool file(s) waiting"));
        var backoff = MinBackoff;
        var nextHeartbeat = DateTime.UtcNow; // the first heartbeat goes out with the first batch, giving an early clock reading

        while (!stoppingToken.IsCancellationRequested)
        {
            await CollectAsync(stoppingToken);
            AddWriterEvents(ref nextHeartbeat);

            if (await FlushAsync(CancellationToken.None))
            {
                backoff = MinBackoff;
                if (CountSpoolFiles() > 0) await ReplaySpoolAsync();
            }
            else
            {
                DrainQueue();   // everything waiting goes to disk, so the queue cannot fill while the database is down
                SpillToSpool();
                try { await Task.Delay(backoff, stoppingToken); }
                catch (OperationCanceledException) { /* shutting down; StopAsync drains what is left */ }
                backoff = TimeSpan.FromSeconds(Math.Min(backoff.TotalSeconds * 2, MaxBackoff.TotalSeconds));
            }
        }
    }

    public override async Task StopAsync(CancellationToken cancellationToken)
    {
        await base.StopAsync(cancellationToken);
        _queue.Enqueue(ServiceEvent(ActivityTypes.AuditWriterStopped, "Audit writer stopping"));
        DrainQueue();
        var lost = _queue.TakeLost();
        if (lost is { } l) _pending.Add(GapEvent(l));
        if (!await FlushAsync(cancellationToken)) SpillToSpool();
    }

    private async Task CollectAsync(CancellationToken stoppingToken)
    {
        if (_pending.Count >= MaxBatch) return;
        try
        {
            using var window = CancellationTokenSource.CreateLinkedTokenSource(stoppingToken);
            window.CancelAfter(TimeSpan.FromSeconds(2));
            while (_pending.Count < MaxBatch && await _queue.Reader.WaitToReadAsync(window.Token))
                while (_pending.Count < MaxBatch && _queue.Reader.TryRead(out var item)) _pending.Add(item);
        }
        catch (OperationCanceledException) { /* batch window elapsed or shutting down */ }
        Volatile.Write(ref _pendingCount, _pending.Count);
    }

    private void DrainQueue()
    {
        while (_queue.Reader.TryRead(out var item)) _pending.Add(item);
        Volatile.Write(ref _pendingCount, _pending.Count);
    }

    private void AddWriterEvents(ref DateTime nextHeartbeat)
    {
        if (_queue.TakeLost() is { } lost) _pending.Add(GapEvent(lost));
        var now = DateTime.UtcNow;
        if (now < nextHeartbeat) return;
        nextHeartbeat = now + _heartbeatInterval;
        var backlog = _pending.Count + (_queue.Reader.CanCount ? _queue.Reader.Count : 0);
        var heartbeat = ServiceEvent(ActivityTypes.AuditHeartbeat,
            $"written={Interlocked.Read(ref _written)}; spooled={Interlocked.Read(ref _spooled)}; spoolFiles={CountSpoolFiles()}; " +
            $"lost={_queue.LostTotal}; failedBatches={Interlocked.Read(ref _failedBatches)}; backlog={backlog}");
        heartbeat.ResultCount = backlog;
        _pending.Add(_queue.Stamp(heartbeat));
    }

    private ActivityEvent GapEvent((long Count, DateTime FirstUtc, DateTime LastUtc) lost)
    {
        var e = ServiceEvent(ActivityTypes.AuditGap,
            $"{lost.Count} audit event(s) could not be recorded between {lost.FirstUtc:O} and {lost.LastUtc:O} (queue full or spool unavailable)");
        e.Outcome = ActivityOutcomes.Failure;
        e.ReasonCode = ReasonCodes.EventsLost;
        e.ResultCount = (int)Math.Min(lost.Count, int.MaxValue);
        _logger.LogCritical("AUDIT GAP: {Count} audit event(s) lost between {FirstUtc:O} and {LastUtc:O}.", lost.Count, lost.FirstUtc, lost.LastUtc);
        return _queue.Stamp(e);
    }

    private static ActivityEvent ServiceEvent(string eventType, string details) => new()
    {
        EventType = eventType, ActorType = ActorTypes.Service, UserName = "system:audit-writer", RouteTemplate = "AuditWriter",
        Outcome = ActivityOutcomes.Success, Details = details, Classified = true,
    };

    private async Task<bool> FlushAsync(CancellationToken cancellationToken)
    {
        while (_pending.Count > 0)
        {
            var batch = _pending.Take(MaxBatch).ToList();
            var now = DateTime.UtcNow;
            // A heartbeat carries the application's clock at the moment of writing; the row's createdDateUtc is the
            // database's. Their difference is drift plus one round trip.
            foreach (var e in batch.Where(e => e.EventType == ActivityTypes.AuditHeartbeat)) e.OccurredUtc = now;
            try
            {
                await WriteAsync(batch, cancellationToken);
                _pending.RemoveRange(0, batch.Count);
                Volatile.Write(ref _pendingCount, _pending.Count);
                Interlocked.Add(ref _written, batch.Count);
                _lastSuccessUtc = DateTime.UtcNow;
                if (_failingSinceUtc is { } since)
                    _logger.LogWarning("Audit writes recovered after failing since {SinceUtc:O}.", since);
                _failingSinceUtc = null;
            }
            catch (Exception ex)
            {
                Interlocked.Increment(ref _failedBatches);
                _failingSinceUtc ??= now;
                _logger.LogError(ex, "Could not write {Count} audit event(s); failing since {SinceUtc:O}. They will be spooled and retried.",
                    batch.Count, _failingSinceUtc);
                return false;
            }
        }
        return true;
    }

    private async Task WriteAsync(IReadOnlyList<ActivityEvent> batch, CancellationToken cancellationToken)
    {
        using var scope = _scopes.CreateScope();
        var connections = scope.ServiceProvider.GetRequiredService<ISqlConnectionFactory>();
        await using var connection = await connections.OpenAsAsync(null, null, cancellationToken);
        await connection.ExecuteAsync(new CommandDefinition("logs.uspInsertUserActivityBatch",
            new { payload = JsonSerializer.Serialize(batch, Json) }, commandType: System.Data.CommandType.StoredProcedure,
            cancellationToken: cancellationToken));
    }

    /// <summary>Moves every pending event to an encrypted, authenticated spool file. If the disk cannot be written either,
    /// keeps up to 50,000 in memory and counts the oldest beyond that as lost.</summary>
    private void SpillToSpool()
    {
        if (_pending.Count == 0) return;
        try
        {
            Directory.CreateDirectory(SpoolPath);
            // A spooled heartbeat still proves the instance was alive, but it reaches the database late, so it cannot
            // measure clock drift. Marked here; logs.uspGetAuditHealth leaves marked heartbeats out of maxClockSkewMs.
            foreach (var e in _pending.Where(e => e.EventType == ActivityTypes.AuditHeartbeat)) e.ReasonCode = ReasonCodes.DelayedWrite;
            var name = $"{DateTime.UtcNow:yyyyMMddHHmmssfff}-{_queue.InstanceId}-{Interlocked.Increment(ref _spoolCounter):D6}";
            var temp = Path.Combine(SpoolPath, name + ".tmp");
            File.WriteAllBytes(temp, _spoolProtector.Protect(JsonSerializer.SerializeToUtf8Bytes(_pending, Json)));
            File.Move(temp, Path.Combine(SpoolPath, name + SpoolExtension));
            Interlocked.Add(ref _spooled, _pending.Count);
            _logger.LogWarning("Spooled {Count} audit event(s) to {File} until the database can be written.", _pending.Count, name + SpoolExtension);
            _pending.Clear();
        }
        catch (Exception ex)
        {
            _logger.LogCritical(ex, "Could not spool {Count} audit event(s) to {SpoolPath}; holding them in memory.", _pending.Count, SpoolPath);
            if (_pending.Count > MaxPending)
            {
                var excess = _pending.Count - MaxPending;
                _pending.RemoveRange(0, excess);
                _queue.RecordLost(excess);
            }
        }
        Volatile.Write(ref _pendingCount, _pending.Count);
    }

    /// <summary>Writes spooled files back, oldest first, deleting each once the database has it. Stops at the first failure.</summary>
    private async Task ReplaySpoolAsync()
    {
        foreach (var file in Directory.EnumerateFiles(SpoolPath, "*" + SpoolExtension).Order(StringComparer.Ordinal))
        {
            List<ActivityEvent>? events;
            try
            {
                events = JsonSerializer.Deserialize<List<ActivityEvent>>(_spoolProtector.Unprotect(File.ReadAllBytes(file)), Json);
            }
            catch (Exception ex)
            {
                // Tampered with, truncated, or encrypted with keys this instance no longer has. Kept for investigation.
                var aside = Path.Combine(SpoolPath, "unreadable");
                Directory.CreateDirectory(aside);
                File.Move(file, Path.Combine(aside, Path.GetFileName(file)), overwrite: true);
                _logger.LogCritical(ex, "Audit spool file {File} could not be read and was moved to {Folder}.", Path.GetFileName(file), aside);
                var gap = ServiceEvent(ActivityTypes.AuditGap, $"Spool file {Path.GetFileName(file)} could not be read; its events are not recorded");
                gap.Outcome = ActivityOutcomes.Failure;
                gap.ReasonCode = ReasonCodes.EventsLost;
                _queue.Enqueue(gap);
                continue;
            }

            try
            {
                foreach (var chunk in (events ?? []).Chunk(MaxBatch)) await WriteAsync(chunk, CancellationToken.None);
                File.Delete(file);
                _logger.LogInformation("Replayed {Count} spooled audit event(s) from {File}.", events?.Count ?? 0, Path.GetFileName(file));
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Replaying audit spool file {File} failed; it will be retried.", Path.GetFileName(file));
                return;
            }
        }
    }

    private int CountSpoolFiles()
    {
        try { return Directory.Exists(SpoolPath) ? Directory.EnumerateFiles(SpoolPath, "*" + SpoolExtension).Count() : 0; }
        catch (IOException) { return -1; }
        catch (UnauthorizedAccessException) { return -1; }
    }
}

public static class ActivityHttpContextExtensions
{
    private const string Key = "smog.activity";

    /// <summary>The audit event for the current request. Controllers classify it; the middleware records it.</summary>
    public static ActivityEvent Activity(this HttpContext context)
    {
        if (context.Items[Key] is not ActivityEvent activity)
        {
            activity = new ActivityEvent();
            context.Items[Key] = activity;
        }
        return activity;
    }

    public static void Audit(this HttpContext context, string eventType, string? entityType = null, object? entityKey = null,
        string? details = null, string? outcome = null, string? userName = null, int? appUserId = null, string? reasonCode = null,
        string? disclosure = null, int? resultCount = null)
    {
        var a = context.Activity();
        a.EventType = eventType;
        a.Classified = true;
        a.EntityType = entityType ?? a.EntityType;
        a.EntityKey = entityKey?.ToString() ?? a.EntityKey;
        a.Details = details ?? a.Details;
        a.Outcome = outcome ?? a.Outcome;
        a.UserName = userName ?? a.UserName;
        a.AppUserId = appUserId ?? a.AppUserId;
        a.ReasonCode = reasonCode ?? a.ReasonCode;
        a.Disclosure = disclosure ?? (eventType == ActivityTypes.PiiReveal ? Disclosures.Full : a.Disclosure);
        a.ResultCount = resultCount ?? a.ResultCount;
    }

    /// <summary>Records an extra event in the same request (e.g. OTP_SENT after LOGIN_PASSWORD_OK).</summary>
    public static void AuditAdditional(this HttpContext context, ActivityQueue queue, string eventType, string? details = null,
        string? userName = null, int? appUserId = null, string outcome = ActivityOutcomes.Success)
    {
        var primary = context.Activity();
        var extra = new ActivityEvent
        {
            EventType = eventType, Details = details, Outcome = outcome,
            UserName = userName ?? primary.UserName, AppUserId = appUserId ?? primary.AppUserId,
            SessionId = primary.SessionId, HttpMethod = context.Request.Method, RequestPath = context.Request.Path,
            StatusCode = 200,
        };
        ActivityLoggingMiddleware.FillRequestFields(context, extra);
        queue.Enqueue(extra);
    }

    /// <summary>The request's correlation id: the W3C trace id when tracing is active, otherwise the request identifier.
    /// Issued by this server: inbound traceparent headers are ignored (<see cref="ServerIssuedTraceIds"/>).</summary>
    public static string CorrelationId(this HttpContext context) =>
        System.Diagnostics.Activity.Current?.TraceId.ToHexString() ?? context.TraceIdentifier;

    /// <summary>Non-secret reference to a session: the first 16 hex characters of SHA-256 of the token. In SQL:
    /// CONVERT (CHAR (16), HASHBYTES ('SHA2_256', sessionToken), 2).</summary>
    public static string? SessionRef(string? sessionToken) =>
        string.IsNullOrEmpty(sessionToken) ? null : Convert.ToHexString(SHA256.HashData(Encoding.ASCII.GetBytes(sessionToken)))[..16];

    internal static string? Truncate(string? s, int max) => s is null ? null : s.Length <= max ? s : s[..max];
}

/// <summary>
/// Records one logs.userActivity row per request: who, which operation and record, the outcome and why, how long it took,
/// from where. Static assets are skipped. Query strings are not recorded (search terms are recorded deliberately by the
/// SEARCH events, where an auditor expects them, with anything SSN-shaped redacted). Sends the correlation id to the
/// client as X-Request-Id, so the reverse proxy or IIS can log it beside its own record of the request.
/// </summary>
public sealed class ActivityLoggingMiddleware(RequestDelegate next, ActivityQueue queue)
{
    private static readonly string[] SkippedPrefixes = ["/lib/", "/app/", "/css/", "/js/", "/img/", "/favicon", "/health", "/.well-known/"];

    /// <summary>Controllers whose {id} route value names a record of this type.</summary>
    private static readonly Dictionary<string, string> EntityByController = new(StringComparer.OrdinalIgnoreCase)
    {
        ["Permits"] = "PERMIT", ["Licenses"] = "LICENSE", ["Users"] = "USER", ["Compliance"] = "VIOLATION", ["Roles"] = "ROLE",
    };

    public async Task InvokeAsync(HttpContext context)
    {
        context.Response.Headers["X-Request-Id"] = context.CorrelationId();

        var path = context.Request.Path.Value ?? "/";
        if (SkippedPrefixes.Any(p => path.StartsWith(p, StringComparison.OrdinalIgnoreCase)))
        {
            await next(context);
            return;
        }

        var activity = context.Activity();
        var stopwatch = Stopwatch.StartNew();
        var failed = false;
        try
        {
            await next(context);
        }
        catch
        {
            failed = true;
            throw;
        }
        finally
        {
            stopwatch.Stop();
            Complete(context, activity, (int)stopwatch.ElapsedMilliseconds, failed);
            queue.Enqueue(activity);
        }
    }

    /// <summary>Request-level fields every event of a request shares, cleaned for storage.</summary>
    internal static void FillRequestFields(HttpContext context, ActivityEvent a)
    {
        var user = context.User;
        if (user.Identity?.IsAuthenticated == true)
        {
            a.AppUserId ??= int.TryParse(user.FindFirstValue(SmogClaims.AppUserId), out var id) ? id : null;
            a.UserName ??= user.FindFirstValue(SmogClaims.UserName);
            a.SessionId ??= ActivityHttpContextExtensions.SessionRef(user.FindFirstValue(SmogClaims.SessionId));
        }
        a.ActorType ??= a.AppUserId is not null ? ActorTypes.User : ActorTypes.Anonymous;
        a.RouteTemplate ??= RouteOf(context);
        a.IpAddress = context.Connection.RemoteIpAddress?.ToString(); // after UseForwardedHeaders: trusted proxies only
        a.ProxyIpAddress = TrustedIngress.ProxyIpAddress(context);
        a.CorrelationId ??= context.CorrelationId();

        a.UserName = AuditText.Clean(a.UserName, 100);
        a.RequestPath = AuditText.Clean(a.RequestPath, 400);
        a.EntityKey = AuditText.Clean(a.EntityKey, 50);
        a.Details = AuditText.Clean(a.Details, 2000);
        a.UserAgent = AuditText.Clean(context.Request.Headers.UserAgent.ToString(), 400);
    }

    private static string? RouteOf(HttpContext context)
    {
        var controller = context.GetRouteValue("controller") as string;
        var action = context.GetRouteValue("action") as string;
        return controller is null || action is null ? null : $"{controller}/{action}";
    }

    private static void Complete(HttpContext context, ActivityEvent a, int durationMs, bool failed)
    {
        var status = failed ? 500 : context.Response.StatusCode;
        a.HttpMethod = context.Request.Method;
        a.RequestPath = context.Request.Path.Value;
        a.StatusCode = status;
        a.DurationMs = durationMs;

        // The record a request was about, when the controller did not say: the {id} of a record-oriented controller.
        // This is what puts the target on a request refused before the action ran (a policy denial of RevealSsn).
        if (a.EntityType is null && context.GetRouteValue("id") is { } routeId
            && context.GetRouteValue("controller") is string controller && EntityByController.TryGetValue(controller, out var entityType))
        {
            a.EntityType = entityType;
            a.EntityKey = routeId.ToString();
        }

        FillRequestFields(context, a);

        if (!a.Classified)
        {
            a.EventType = context.Request.Path.StartsWithSegments("/api") ? ActivityTypes.ApiRequest
                : HttpMethods.IsGet(context.Request.Method) ? ActivityTypes.PageView
                : ActivityTypes.Request;
        }

        a.Outcome ??= status switch
        {
            401 or 403 => ActivityOutcomes.Denied,
            >= 400 => ActivityOutcomes.Failure,
            _ => ActivityOutcomes.Success,
        };
        if (status == StatusCodes.Status429TooManyRequests && !a.Classified)
        {
            a.EventType = ActivityTypes.RateLimited;
            a.Outcome = ActivityOutcomes.Denied;
            a.ReasonCode ??= ReasonCodes.RateLimit;
        }
        if (a.Outcome == ActivityOutcomes.Denied && !a.Classified)
        {
            a.EventType = ActivityTypes.AccessDenied;
            a.ReasonCode ??= ReasonCodes.PolicyDenied;
        }
        if (a.Outcome != ActivityOutcomes.Success) a.ReasonCode ??= $"HTTP_{status}";

        // A request for a full SSN that did not succeed disclosed nothing; say so, so "no disclosure" is explicit.
        if (a.Outcome != ActivityOutcomes.Success && a.RouteTemplate?.EndsWith("/RevealSsn", StringComparison.OrdinalIgnoreCase) == true)
            a.Disclosure = Disclosures.None;
    }
}

/// <summary>
/// Makes the correlation id server-issued. ASP.NET Core would otherwise adopt the trace id from an inbound traceparent
/// header, letting any client choose the id its requests are recorded under, including one that collides with another
/// request's. Registered as the DistributedContextPropagator, it extracts nothing and injects nothing (the application
/// makes no outbound HTTP calls to propagate to).
/// </summary>
public sealed class ServerIssuedTraceIds : DistributedContextPropagator
{
    public override IReadOnlyCollection<string> Fields { get; } = [];

    public override void Inject(System.Diagnostics.Activity? activity, object? carrier, PropagatorSetterCallback? setter) { }

    public override void ExtractTraceIdAndState(object? carrier, PropagatorGetterCallback? getter, out string? traceId, out string? traceState)
    {
        traceId = null;
        traceState = null;
    }

    public override IEnumerable<KeyValuePair<string, string?>>? ExtractBaggage(object? carrier, PropagatorGetterCallback? getter) => null;
}
