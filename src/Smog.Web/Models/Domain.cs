namespace Smog.Web.Models;

// Row shapes returned by the stored procedures. Dapper maps the procedures' camelCase columns to these properties
// case-insensitively.

public sealed class PagedResult<T>
{
    public required IReadOnlyList<T> Items { get; init; }
    public int TotalCount { get; init; }
    public int PageNumber { get; init; }
    public int PageSize { get; init; }
}

public sealed class RecentRecord
{
    public int RecordId { get; set; }
    public string? RecordNumber { get; set; }
    public string RecordName { get; set; } = "";
    public string? CountyName { get; set; }
    public int? ControlNumber { get; set; }
    public string StatusCode { get; set; } = "";
    public string StatusName { get; set; } = "";
    public DateTime ChangedUtc { get; set; }
    public bool IsPersonal { get; set; }
}

public sealed class County
{
    public int CountyId { get; set; }
    public string CountyName { get; set; } = "";
    public string FipsCode { get; set; } = "";
}

public sealed class WorkflowStep
{
    public string StatusCode { get; set; } = "";
    public string StatusName { get; set; } = "";
    public int SortOrder { get; set; }
    public bool RequiresApprover { get; set; }
}

public sealed class LicenseOption
{
    public int LicenseId { get; set; }
    public string? LicenseNumber { get; set; }
    public string CompanyName { get; set; } = "";
    public string Label => LicenseNumber is null ? $"{CompanyName} (number pending)" : $"{LicenseNumber} - {CompanyName}";
}

public sealed class UserOption
{
    public int AppUserId { get; set; }
    public string DisplayName { get; set; } = "";
}

public sealed class Lookups
{
    public IReadOnlyList<County> Counties { get; init; } = [];
    public IReadOnlyList<WorkflowStep> PermitSteps { get; init; } = [];
    public IReadOnlyList<WorkflowStep> LicenseSteps { get; init; } = [];
    public IReadOnlyList<LicenseOption> Licenses { get; init; } = [];
    public IReadOnlyList<UserOption> Reviewers { get; init; } = [];
}

public sealed class DashboardSummary
{
    public int PermitCount { get; set; }
    public int LicenseCount { get; set; }
    public int OpenViolationCount { get; set; }
    public int ReceiptCount { get; set; }
    public decimal ReceiptTotalFiscalYear { get; set; }
    public int PendingBondCount { get; set; }
}

public sealed class PermitQueueItem
{
    public int PermitId { get; set; }
    public string? PermitNumber { get; set; }
    public string CommonName { get; set; } = "";
    public string CountyName { get; set; } = "";
    public string StatusCode { get; set; } = "";
    public string StatusName { get; set; } = "";
}

public sealed class LicenseQueueItem
{
    public int LicenseId { get; set; }
    public string? LicenseNumber { get; set; }
    public string CompanyName { get; set; } = "";
    public string StatusCode { get; set; } = "";
    public string StatusName { get; set; } = "";
}

public sealed class Alert
{
    public string AlertType { get; set; } = "";
    public string Severity { get; set; } = "info";
    public string Title { get; set; } = "";
    public string Detail { get; set; } = "";
    public string EntityType { get; set; } = "";
    public int EntityId { get; set; }
    public DateTime? DueDate { get; set; }
}

public sealed class SearchHit
{
    public static readonly IReadOnlyDictionary<string, string> Types = new Dictionary<string, string>
    {
        ["PERMIT"] = "Permit", ["LICENSE"] = "License", ["BOND"] = "Bond", ["VIOLATION"] = "Violation",
    };

    public string EntityType { get; set; } = "";
    public int EntityId { get; set; }
    public string Title { get; set; } = "";
    public string Subtitle { get; set; } = "";
    public string? RecordNumber { get; set; }

    public string Url => EntityType switch
    {
        "LICENSE" => $"/Licenses/Details/{EntityId}",
        "BOND" => $"/Financials?bond-q={Uri.EscapeDataString(RecordNumber ?? "")}#bonds-heading",
        "VIOLATION" => $"/Compliance?q={Uri.EscapeDataString(RecordNumber ?? "")}",
        _ => $"/Permits/Details/{EntityId}",
    };
}

public sealed class PermitListItem
{
    public string ApplicationTypeCode { get; set; } = "NEW";
    public DateTime? ActualEndDate { get; set; }
    public int PermitId { get; set; }
    public string? PermitNumber { get; set; }
    public string CommonName { get; set; } = "";
    public string PermitTypeCode { get; set; } = "";
    public string CountyName { get; set; } = "";
    public string? ReviewerName { get; set; }
    public int? LicenseId { get; set; }
    public string? LicenseNumber { get; set; }
    public string StatusCode { get; set; } = "";
    public string StatusName { get; set; } = "";
    public DateTime? ExpirationDate { get; set; }
    public int TotalCount { get; set; }
}

public sealed class PermitDetail
{
    public string ApplicationTypeCode { get; set; } = "NEW";
    public int? SourcePermitId { get; set; }
    public int? ReplacedByPermitId { get; set; }
    public int? PendingApplicationId { get; set; }
    public DateTime? ActualEndDate { get; set; }
    public bool TransferConsentConfirmed { get; set; }
    public bool HasPendingRenewal { get; set; }
    public int PermitId { get; set; }
    public string? PermitNumber { get; set; }
    public string CommonName { get; set; } = "";
    public string PermitTypeCode { get; set; } = "";
    public int? LicenseId { get; set; }
    public string? LicenseNumber { get; set; }
    public string? CompanyName { get; set; }
    public int CountyId { get; set; }
    public string CountyName { get; set; } = "";
    public string StatusCode { get; set; } = "";
    public string StatusName { get; set; } = "";
    public int StatusSortOrder { get; set; }
    public bool IsPaused { get; set; }
    public DateTime? ApplicationReceivedDate { get; set; }
    public int? ReviewerAppUserId { get; set; }
    public string? ReviewerName { get; set; }
    public decimal? Acreage { get; set; }
    public string? NpdesNumber { get; set; }
    public string? SicCode { get; set; }
    public DateTime? EffectiveDate { get; set; }
    public DateTime? ExpirationDate { get; set; }
    public decimal? Latitude { get; set; }
    public decimal? Longitude { get; set; }
    public string? OwnerFirstName { get; set; }
    public string? OwnerLastName { get; set; }
    public string? OwnerSsnLast4 { get; set; }
    public string? FederalTaxId { get; set; }
    public decimal? WetlandAcres { get; set; }
    public bool BlastingRequired { get; set; }
    public bool ReforestationRequired { get; set; }
    public decimal BondRatePerAcre { get; set; }
    public decimal RequiredBondAmount { get; set; }
    public decimal BondCoverageAmount { get; set; }
    public string ModifiedBy { get; set; } = "";
    public DateTime ModifiedDateUtc { get; set; }

    public string PermitTypeName => PermitTypes.Name(PermitTypeCode);
    public string DisplayNumber => PermitNumber ?? "Number pending";
    public DateTime? TermEnd => ActualEndDate ?? ExpirationDate;
    public bool CanStartFollowUp => PermitTypeCode == "SP" && PermitNumber is not null && LicenseId is not null
        && ReplacedByPermitId is null && (StatusCode is "ISS" or "EXPIRED");
    public bool IdentityLocked => SourcePermitId is not null || WorkflowTiming.IsIssuedTerm(StatusCode);
}

public static class PermitTypes
{
    public static readonly IReadOnlyDictionary<string, string> All = new Dictionary<string, string>
    {
        ["SP"] = "Surface Mine",
        ["GO"] = "Oil & Gas",
    };

    public static string Name(string code) => All.TryGetValue(code, out var name) ? name : code;
}

public sealed class Bond
{
    public int BondId { get; set; }
    public string BondNumber { get; set; } = "";
    public int PermitId { get; set; }
    public string? PermitNumber { get; set; }
    public string? CommonName { get; set; }
    public string? CountyName { get; set; }
    public decimal BondAmount { get; set; }
    public string IssuedBy { get; set; } = "";
    public string BondTypeCode { get; set; } = "";
    public string ActionTypeCode { get; set; } = "";
    public DateTime IssueDate { get; set; }
    public string BondStatusCode { get; set; } = "";
    public string DecisionCode { get; set; } = "";
    public DateTime? ReplacementDueDate { get; set; }
    public int TotalCount { get; set; }
}

public static class BondCodes
{
    public static readonly IReadOnlyDictionary<string, string> Types = new Dictionary<string, string>
    {
        ["SB"] = "Surety bond", ["CH"] = "Check", ["LC"] = "Letter of credit", ["CD"] = "Certificate of deposit",
    };
    public static readonly string[] Actions = ["BOND", "REPLACEMENT"];
    public static readonly string[] Statuses = ["PENDING", "ISSUED", "RELEASED"];
    public static readonly string[] Decisions = ["UNDER REVIEW", "APPROVED", "DENIED"];
}

public sealed class AnnualReport
{
    public int AnnualReportId { get; set; }
    public short ReportYear { get; set; }
    public DateTime ReceivedDate { get; set; }
    public decimal? TonsMined { get; set; }
    public decimal? MineralValue { get; set; }
    public decimal? AcresDisturbed { get; set; }
    public decimal? AcresReclaimed { get; set; }
    public string ReportStatusCode { get; set; } = "";
}

public sealed class BlastRecord
{
    public int BlastRecordId { get; set; }
    public DateTime BlastLocalDateTime { get; set; }
    public decimal? PpvPrimary { get; set; }
    public decimal? PpvSecondary { get; set; }
    public decimal? PpvTertiary { get; set; }
    public decimal? PeakSoundDb { get; set; }
    public string? BlastLocation { get; set; }
}

public sealed class Violation
{
    public int ViolationId { get; set; }
    public string ViolationNumber { get; set; } = "";
    public int PermitId { get; set; }
    public string? PermitNumber { get; set; }
    public string? CommonName { get; set; }
    public string? CountyName { get; set; }
    public string Reason { get; set; } = "";
    public decimal PenaltyAmount { get; set; }
    public string ViolationStatusCode { get; set; } = "";
    public DateTime IssuedDate { get; set; }
    public DateTime? DueDate { get; set; }
    public DateTime? ResolvedDate { get; set; }
    public DateTime? CreatedDateUtc { get; set; }
    /// <summary>How many notices matched across all pages of the filtered grid.</summary>
    public int TotalMatches { get; set; }
    public bool IsOpen => ViolationStatusCode == "INVESTIGATED";
}

public sealed class WorkflowEvent
{
    public long WorkflowEventId { get; set; }
    public string ActionCode { get; set; } = "STEP";
    public string? FromStatusCode { get; set; }
    public string ToStatusCode { get; set; } = "";
    public string? ActorName { get; set; }
    public string? Comment { get; set; }
    public DateTime OccurredUtc { get; set; }

    public string ActionLabel => ActionCode switch
    {
        "PAUSE" => "Application paused",
        "RESTART" => "Application restarted",
        "STOP" => ToStatusCode == "DENIED" ? "Application denied" : "Application withdrawn",
        "EXPIRE" => "Permit term expired",
        "TERMINATE" => "Permit terminated",
        "EXTEND" => "Permit term extended",
        "SUPERSEDE" => "Term replaced",
        _ => FromStatusCode is null ? $"Created at {ToStatusCode}" : $"{FromStatusCode} → {ToStatusCode}",
    };
}

public sealed class LicenseListItem
{
    public string ApplicationTypeCode { get; set; } = "NEW";
    public int LicenseId { get; set; }
    public string? LicenseNumber { get; set; }
    public string CompanyName { get; set; } = "";
    public int? ControlNumber { get; set; }
    public string StatusCode { get; set; } = "";
    public string StatusName { get; set; } = "";
    public DateTime ApplicationDate { get; set; }
    public DateTime? LastActionDate { get; set; }
    public int TotalCount { get; set; }
}

public sealed class LicenseDetail
{
    public string ApplicationTypeCode { get; set; } = "NEW";
    public int? SourceLicenseId { get; set; }
    public int? ReplacedByLicenseId { get; set; }
    public int? PendingApplicationId { get; set; }
    public DateTime? ActualEndDate { get; set; }
    public int LicenseId { get; set; }
    public string? LicenseNumber { get; set; }
    public string CompanyName { get; set; } = "";
    public int? ControlNumber { get; set; }
    public string? LicenseeSsnLast4 { get; set; }
    public string? FederalTaxId { get; set; }
    public string StatusCode { get; set; } = "";
    public string StatusName { get; set; } = "";
    public int StatusSortOrder { get; set; }
    public bool IsPaused { get; set; }
    public DateTime ApplicationDate { get; set; }
    public DateTime? ExpirationDate { get; set; }
    public DateTime? LastActionDate { get; set; }
    public string ModifiedBy { get; set; } = "";
    public DateTime ModifiedDateUtc { get; set; }
    public string DisplayNumber => LicenseNumber ?? "Number pending";
    public bool IsExpired => StatusCode == "ISS" && ExpirationDate is DateTime date && date.Date < DateTime.Today;
    public bool CanRenew => LicenseNumber is not null && ReplacedByLicenseId is null && StatusCode is ("ISS" or "EXPIRED");
}

public sealed class LicensePermit
{
    public int PermitId { get; set; }
    public string? PermitNumber { get; set; }
    public string CommonName { get; set; } = "";
    public string StatusName { get; set; } = "";
}

public sealed class FeeReceipt
{
    public int FeeReceiptId { get; set; }
    public string ReceiptNumber { get; set; } = "";
    public string ReceiptTypeCode { get; set; } = "";
    public decimal Amount { get; set; }
    public DateTime ReceivedDate { get; set; }
    public string ReceiptStatusCode { get; set; } = "";
    public int? PermitId { get; set; }
    public string? PermitNumber { get; set; }
    public string? PermitName { get; set; }
    public string? PermitCounty { get; set; }
    public int? LicenseId { get; set; }
    public string? LicenseNumber { get; set; }
    public string? LicenseCompany { get; set; }
    public int? LicenseControlNumber { get; set; }
    public string? Notes { get; set; }
    public int TotalMatches { get; set; }

    public string? PermitLabel => PermitId is { } id
        ? PermitName is null ? $"Permit record {id}" : ReceiptRecordChoice.Describe(id, PermitNumber, PermitName, PermitCounty)
        : null;

    public string? LicenseLabel => LicenseId is { } id
        ? LicenseCompany is null ? $"License record {id}" : ReceiptRecordChoice.DescribeLicense(id, LicenseNumber, LicenseCompany, LicenseControlNumber)
        : null;
}

public sealed record ReceiptRecordChoice(int Id, string Label)
{
    public static string Describe(int id, string? number, string name, string? detail = null) =>
        string.Join(" · ", new[] { number ?? $"Number pending (record {id})", name, detail }.Where(s => !string.IsNullOrWhiteSpace(s)));

    public static string DescribeLicense(int id, string? number, string company, int? controlNumber) =>
        Describe(id, number, company, controlNumber is { } control ? $"Control {control}" : null);
}

public static class ReceiptTypes
{
    public static readonly IReadOnlyDictionary<string, string> All = new Dictionary<string, string>
    {
        ["PERMIT_APP"] = "Permit application fee",
        ["LICENSE_FEE"] = "License fee",
        ["VIOLATION_FINE"] = "Violation assessment fine",
        ["OTHER"] = "Other",
    };
    public static string Name(string code) => All.TryGetValue(code, out var name) ? name : code;
}

public sealed class MapSite
{
    public int PermitId { get; set; }
    public string? PermitNumber { get; set; }
    public string CommonName { get; set; } = "";
    public string PermitTypeCode { get; set; } = "";
    public string CountyName { get; set; } = "";
    public string StatusName { get; set; } = "";
    public decimal Latitude { get; set; }
    public decimal Longitude { get; set; }
    public decimal? Acreage { get; set; }
    public int TotalMatches { get; set; }
}

public sealed class ProductionSummary
{
    public short ReportYear { get; set; }
    public string PermitTypeCode { get; set; } = "";
    public int ReportCount { get; set; }
    public decimal TonsMined { get; set; }
    public decimal MineralValue { get; set; }
    public decimal AcresDisturbed { get; set; }
    public decimal AcresReclaimed { get; set; }
}

public sealed class ExpiringPermit
{
    public int PermitId { get; set; }
    public string? PermitNumber { get; set; }
    public string CommonName { get; set; } = "";
    public string CountyName { get; set; } = "";
    public DateTime ExpirationDate { get; set; }
}

public sealed class DictionaryColumn
{
    public string SchemaName { get; set; } = "";
    public string TableName { get; set; } = "";
    public string? TableDescription { get; set; }
    public int ColumnOrdinal { get; set; }
    public string ColumnName { get; set; } = "";
    public string DataType { get; set; } = "";
    public bool IsNullable { get; set; }
    public bool IsPrimaryKey { get; set; }
    public string? ReferencesTable { get; set; }
    public string? ColumnDescription { get; set; }
}

public sealed class UserActivityRow
{
    public long UserActivityId { get; set; }
    public DateTime OccurredUtc { get; set; }
    public int? AppUserId { get; set; }
    public string? UserName { get; set; }
    public string? SessionId { get; set; }
    public string EventType { get; set; } = "";
    public string? HttpMethod { get; set; }
    public string? RequestPath { get; set; }
    public string? EntityType { get; set; }
    public string? EntityKey { get; set; }
    public int? StatusCode { get; set; }
    public int? DurationMs { get; set; }
    public string? IpAddress { get; set; }
    public string? ProxyIpAddress { get; set; }
    public string? UserAgent { get; set; }
    public string? Outcome { get; set; }
    public string? Details { get; set; }
    public string? CorrelationId { get; set; }
    public Guid? EventId { get; set; }
    public string? ActorType { get; set; }
    public string? RouteTemplate { get; set; }
    public string? ReasonCode { get; set; }
    public string? Disclosure { get; set; }
    public int? ResultCount { get; set; }
    public string? HostName { get; set; }
    public int TotalCount { get; set; }
}

/// <summary>One application instance's audit writer, from logs.uspGetAuditHealth.</summary>
public sealed class AuditHealthRow
{
    public string InstanceId { get; set; } = "";
    public string? HostName { get; set; }
    public string? EnvironmentName { get; set; }
    public DateTime FirstEventUtc { get; set; }
    public DateTime LastEventUtc { get; set; }
    public DateTime? LastHeartbeatUtc { get; set; }
    public int MinutesSinceHeartbeat { get; set; }
    public long? LastSequenceNumber { get; set; }
    public int RecordedEvents { get; set; }
    public int SequenceGaps { get; set; }
    public long MissingEvents { get; set; }
    public long ReportedLostEvents { get; set; }
    public int? MaxClockSkewMs { get; set; }
    public string WriterState { get; set; } = "";

    /// <summary>
    /// Health problems as findings, for the Unusual activity list and the alert job: a writer that went quiet
    /// (AUDIT_HEARTBEAT_MISSING) or ended without a clean stop, events missing from a sequence or reported lost, and a
    /// clock more than <paramref name="clockSkewThresholdMs"/> from the database server's.
    /// </summary>
    public static List<UnusualActivityFinding> ToFindings(IEnumerable<AuditHealthRow> rows, DateTime sinceUtc, int clockSkewThresholdMs = 5000)
    {
        var findings = new List<UnusualActivityFinding>();
        foreach (var r in rows.Where(r => r.LastEventUtc >= sinceUtc))
        {
            var who = $"instance {r.InstanceId[..Math.Min(8, r.InstanceId.Length)]} on {r.HostName ?? "unknown host"}";
            UnusualActivityFinding F(string type, long count, DateTime last, string detail) => new()
            {
                FindingType = type, Severity = "high", UserName = who, EventCount = (int)Math.Min(count, int.MaxValue),
                FirstUtc = r.FirstEventUtc, LastUtc = last, Detail = detail,
            };
            if (r.WriterState == "STALE")
                findings.Add(F("AUDIT_HEARTBEAT_MISSING", r.MinutesSinceHeartbeat, r.LastHeartbeatUtc ?? r.FirstEventUtc,
                    $"Audit logging: no heartbeat for {r.MinutesSinceHeartbeat} minutes. The application instance may have stopped recording."));
            if (r.WriterState == "ENDED_WITHOUT_STOP")
                findings.Add(F("AUDIT_WRITER_ENDED_UNEXPECTEDLY", 1, r.LastEventUtc,
                    "Audit logging: the instance ended without a clean shutdown. Events it had not yet written after its last recorded event may be lost."));
            if (r.MissingEvents > 0)
                findings.Add(F("AUDIT_SEQUENCE_GAP", r.MissingEvents, r.LastEventUtc,
                    $"Audit logging: {r.MissingEvents} event(s) missing from the instance's sequence ({r.SequenceGaps} gap(s))."));
            if (r.ReportedLostEvents > 0)
                findings.Add(F("AUDIT_EVENTS_LOST", r.ReportedLostEvents, r.LastEventUtc,
                    $"Audit logging: the instance reported {r.ReportedLostEvents} event(s) it could not record."));
            if (r.MaxClockSkewMs > clockSkewThresholdMs)
                findings.Add(F("AUDIT_CLOCK_DRIFT", r.MaxClockSkewMs.Value, r.LastHeartbeatUtc ?? r.LastEventUtc,
                    $"Audit logging: the application clock differed from the database server's by up to {r.MaxClockSkewMs} ms in the last 24 hours. Check time synchronization."));
        }
        return findings;
    }
}

public sealed class UnusualActivityFinding
{
    public string FindingType { get; set; } = "";
    public string Severity { get; set; } = "";
    public string? UserName { get; set; }
    public string? IpAddress { get; set; }
    public int EventCount { get; set; }
    public DateTime FirstUtc { get; set; }
    public DateTime LastUtc { get; set; }
    public string Detail { get; set; } = "";
}

public sealed class LoginUser
{
    public int AppUserId { get; set; }
    public string UserName { get; set; } = "";
    public string DisplayName { get; set; } = "";
    public string Email { get; set; } = "";
    public string? PasswordHash { get; set; }
    public DateTime? PasswordChangedUtc { get; set; }
    public bool IsActive { get; set; }
    public int FailedLoginCount { get; set; }
    public DateTime? LockoutEndUtc { get; set; }
}

public sealed class UserPrincipal
{
    public int AppUserId { get; set; }
    public string UserName { get; set; } = "";
    public string DisplayName { get; set; } = "";
    public string Email { get; set; } = "";
    public string? JobTitle { get; set; }
    public bool IsActive { get; set; }
    public string RoleCode { get; set; } = "";
    public string RoleName { get; set; } = "";
    public bool SeesAllCounties { get; set; }

    /// <summary>The role's county list (empty when the role covers all counties).</summary>
    public IReadOnlyList<int> CountyIds { get; set; } = [];

    /// <summary>The permission codes the role holds (auth.rolePermission).</summary>
    public IReadOnlyList<string> Permissions { get; set; } = [];
}

public sealed class OtpVerifyResult
{
    public string ResultCode { get; set; } = "";
    public int? AppUserId { get; set; }
    public int RemainingAttempts { get; set; }
}

public sealed class PasswordResetResult
{
    public string ResultCode { get; set; } = "";
    public int? AppUserId { get; set; }
    public string? UserName { get; set; }
    public string? Email { get; set; }
    public string? DisplayName { get; set; }
}

public sealed class UserListItem
{
    public int AppUserId { get; set; }
    public string UserName { get; set; } = "";
    public string DisplayName { get; set; } = "";
    public string Email { get; set; } = "";
    public string? JobTitle { get; set; }
    public bool IsActive { get; set; }
    public int FailedLoginCount { get; set; }
    public DateTime? LockoutEndUtc { get; set; }
    public DateTime? LastLoginUtc { get; set; }
    public bool HasPassword { get; set; }
    public string RoleCode { get; set; } = "";
    public string RoleName { get; set; } = "";
    public string? CountyNames { get; set; }
    public bool IsLockedOut => LockoutEndUtc > DateTime.UtcNow;
    public string AccountStatus => !IsActive ? "Disabled" : IsLockedOut ? "Locked out" : !HasPassword ? "No password" : "Active";
}

/// <summary>A role as the Roles and Users screens list it. Permissions are codes from the catalog (auth.permission).</summary>
public sealed class RoleItem
{
    public int RoleId { get; set; }
    public string RoleCode { get; set; } = "";
    public string RoleName { get; set; } = "";
    public string? RoleDescription { get; set; }
    public bool SeesAllCounties { get; set; }
    public string Jurisdiction { get; set; } = "";
    public int UserCount { get; set; }

    /// <summary>Whether the signed-in administrator may give this role to a user (the database decides).</summary>
    public bool IsAssignable { get; set; }

    public HashSet<string> Permissions { get; set; } = [];
}

public sealed class RoleDetail
{
    public int RoleId { get; set; }
    public string RoleCode { get; set; } = "";
    public string RoleName { get; set; } = "";
    public string? RoleDescription { get; set; }
    public bool SeesAllCounties { get; set; }
    public int UserCount { get; set; }
    public List<int> CountyIds { get; set; } = [];
    public HashSet<string> Permissions { get; set; } = [];
}
