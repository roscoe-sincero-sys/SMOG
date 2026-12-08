using System.Data;
using System.Text.Json;
using Dapper;
using Smog.Web.Infrastructure.Data;
using Smog.Web.Infrastructure.Security;
using Smog.Web.Models;

namespace Smog.Web.Data;

/// <summary>Stored-procedure access through Dapper. Every call goes through <see cref="ISqlConnectionFactory"/>, so it
/// carries the signed-in user's identity for row-level security and auditing.</summary>
public abstract class RepositoryBase(ISqlConnectionFactory connections)
{
    protected ISqlConnectionFactory Connections { get; } = connections;

    protected Task<List<T>> QueryAsync<T>(string procedure, object? args = null) =>
        DbErrors.Translate(async () =>
        {
            await using var c = await Connections.OpenAsync();
            return (await c.QueryAsync<T>(procedure, args, commandType: CommandType.StoredProcedure)).AsList();
        });

    protected Task<T?> QuerySingleAsync<T>(string procedure, object? args = null) =>
        DbErrors.Translate(async () =>
        {
            await using var c = await Connections.OpenAsync();
            return await c.QueryFirstOrDefaultAsync<T>(procedure, args, commandType: CommandType.StoredProcedure);
        });

    protected Task<T> QueryMultipleAsync<T>(string procedure, object? args, Func<SqlMapper.GridReader, Task<T>> read) =>
        DbErrors.Translate(async () =>
        {
            await using var c = await Connections.OpenAsync();
            await using var grid = await c.QueryMultipleAsync(procedure, args, commandType: CommandType.StoredProcedure);
            return await read(grid);
        });

    protected static PagedResult<T> Page<T>(List<T> rows, int pageNumber, int pageSize, Func<T, int> total) => new()
    {
        Items = rows,
        TotalCount = rows.Count > 0 ? total(rows[0]) : 0,
        PageNumber = pageNumber,
        PageSize = pageSize,
    };
}

public sealed record UserSessionState(string SessionState, int AppUserId, string? EndReasonCode)
{
    public bool IsActive => SessionState == "ACTIVE";
}

/// <summary>Per-user limits on full-SSN reveals (Security:MaxSsnRevealsPerHour / PerDay), enforced by the database.</summary>
public sealed record SsnRevealQuota(int PerHour, int PerDay)
{
    public static SsnRevealQuota From(IConfiguration c) =>
        new(c.GetValue("Security:MaxSsnRevealsPerHour", 20), c.GetValue("Security:MaxSsnRevealsPerDay", 60));
}

public sealed record SearchQuery(string? SearchText, int PageNumber = 1, int PageSize = 25, string? SortBy = null, bool SortDescending = false);

public sealed class LookupRepository(ISqlConnectionFactory c) : RepositoryBase(c)
{
    public Task<List<County>> GetCountiesAsync() => QueryAsync<County>("dbo.uspGetLookups", new { countiesOnly = true });

    public Task<Lookups> GetAsync() => QueryMultipleAsync("dbo.uspGetLookups", null, async g => new Lookups
    {
        Counties = (await g.ReadAsync<County>()).AsList(),
        PermitSteps = (await g.ReadAsync<WorkflowStep>()).AsList(),
        LicenseSteps = (await g.ReadAsync<WorkflowStep>()).AsList(),
        Licenses = (await g.ReadAsync<LicenseOption>()).AsList(),
        Reviewers = (await g.ReadAsync<UserOption>()).AsList(),
    });

    public Task<List<DictionaryColumn>> GetDataDictionaryAsync() => QueryAsync<DictionaryColumn>("dbo.uspGetDataDictionary");
}

public sealed class DashboardRepository(ISqlConnectionFactory c) : RepositoryBase(c)
{
    public Task<(DashboardSummary Summary, List<PermitQueueItem> Permits, List<LicenseQueueItem> Licenses)> GetAsync() =>
        QueryMultipleAsync("dbo.uspGetDashboardSummary", new { queueSize = 8 }, async g => (
            await g.ReadSingleAsync<DashboardSummary>(),
            (await g.ReadAsync<PermitQueueItem>()).AsList(),
            (await g.ReadAsync<LicenseQueueItem>()).AsList()));

    public Task<List<Alert>> GetAlertsAsync() => QueryAsync<Alert>("dbo.uspGetAlerts", new { expiringWithinDays = 90 });

    public Task<List<SearchHit>> GlobalSearchAsync(string text, string? entityType, int maxPerType) =>
        QueryAsync<SearchHit>("dbo.uspGlobalSearch", new { searchText = text, entityType, maxPerType });
}

public sealed class PermitSave
{
    public int? PermitId { get; set; }
    public string? PermitNumber { get; set; }
    public string? InitialStatusCode { get; set; }
    public string CommonName { get; set; } = "";
    public string PermitTypeCode { get; set; } = "SP";
    public int? LicenseId { get; set; }
    public int CountyId { get; set; }
    public int? ReviewerAppUserId { get; set; }
    public decimal? Acreage { get; set; }
    public string? NpdesNumber { get; set; }
    public string? SicCode { get; set; }
    public DateTime? EffectiveDate { get; set; }
    public DateTime? ApplicationReceivedDate { get; set; }
    public bool UpdateApplicationReceivedDate { get; set; }
    public DateTime? ExpirationDate { get; set; }
    public decimal? Latitude { get; set; }
    public decimal? Longitude { get; set; }
    public string? OwnerFirstName { get; set; }
    public string? OwnerLastName { get; set; }
    public bool UpdateOwnerSsn { get; set; }
    public byte[]? OwnerSsnCipher { get; set; }
    public string? OwnerSsnLast4 { get; set; }
    public string? FederalTaxId { get; set; }
    public decimal? WetlandAcres { get; set; }
    public bool BlastingRequired { get; set; }
    public bool ReforestationRequired { get; set; }
    public decimal BondRatePerAcre { get; set; } = 1250m;
    public Guid? SubmissionKey { get; set; }
}

public sealed class PermitRepository(ISqlConnectionFactory c) : RepositoryBase(c)
{
    public Task<List<RecentRecord>> GetRecentAsync() =>
        QueryAsync<RecentRecord>("dbo.uspGetRecentRecords", new { entityType = "PERMIT" });

    public async Task<PagedResult<PermitListItem>> SearchAsync(SearchQuery q, string? statusCode, int? countyId, string? typeCode,
        int? reviewerAppUserId = null, int? expirationDays = null, string? recordView = null)
    {
        var rows = await QueryAsync<PermitListItem>("dbo.uspSearchPermits", new
        {
            searchText = q.SearchText, permitStatusCode = statusCode, countyId, permitTypeCode = typeCode, reviewerAppUserId, expirationDays, recordView,
            pageNumber = q.PageNumber, pageSize = q.PageSize, sortBy = q.SortBy ?? "commonName", sortDescending = q.SortDescending,
        });
        return Page(rows, q.PageNumber, q.PageSize, r => r.TotalCount);
    }

    public Task<(PermitDetail? Permit, List<WorkflowStep> Steps)> GetAsync(int permitId) =>
        QueryMultipleAsync("dbo.uspGetPermit", new { permitId }, async g => (
            await g.ReadFirstOrDefaultAsync<PermitDetail>(),
            (await g.ReadAsync<WorkflowStep>()).AsList()));

    public Task<List<Bond>> GetBondsAsync(int permitId) => QueryAsync<Bond>("dbo.uspGetPermitBonds", new { permitId });
    public Task<List<AnnualReport>> GetAnnualReportsAsync(int permitId) => QueryAsync<AnnualReport>("dbo.uspGetPermitAnnualReports", new { permitId });
    public Task<List<BlastRecord>> GetBlastRecordsAsync(int permitId) => QueryAsync<BlastRecord>("dbo.uspGetPermitBlastRecords", new { permitId });
    public Task<List<Violation>> GetViolationsAsync(int permitId) => QueryAsync<Violation>("dbo.uspGetPermitViolations", new { permitId });

    /// <summary>Returns the encrypted SSN and records the disclosure; refused (QuotaExceededException) past the user's quota.</summary>
    public async Task<byte[]?> GetOwnerSsnCipherAsync(int permitId, SsnRevealQuota quota) =>
        await QuerySingleAsync<byte[]>("dbo.uspGetPermitOwnerSsn", new { permitId, maxPerHour = quota.PerHour, maxPerDay = quota.PerDay });

    public Task<int> SaveAsync(PermitSave p) => QuerySingleAsync<int>("dbo.uspSavePermit", p)!;

    public async Task<(string StatusCode, string? PermitNumber)> AdvanceAsync(int permitId, string expectedStatusCode, string? comment)
    {
        var r = await QuerySingleAsync<(string, string?)>("dbo.uspAdvancePermitStatus", new { permitId, expectedStatusCode, comment });
        return r;
    }

    public Task<int> SaveAnnualReportAsync(int permitId, short reportYear, DateTime? receivedDate, decimal? tonsMined, decimal? mineralValue,
        decimal? acresDisturbed, decimal? acresReclaimed, string reportStatusCode) =>
        QuerySingleAsync<int>("dbo.uspSaveAnnualReport", new { permitId, reportYear, receivedDate, tonsMined, mineralValue, acresDisturbed, acresReclaimed, reportStatusCode });

    public Task<int> SaveBlastRecordAsync(int permitId, DateTime blastLocalDateTime, decimal? ppvPrimary, decimal? ppvSecondary,
        decimal? ppvTertiary, decimal? peakSoundDb, string? blastLocation) =>
        QuerySingleAsync<int>("dbo.uspSaveBlastRecord", new { permitId, blastLocalDateTime, ppvPrimary, ppvSecondary, ppvTertiary, peakSoundDb, blastLocation });
}

public sealed class WorkflowRepository(ISqlConnectionFactory c) : RepositoryBase(c)
{
    public Task<List<WorkflowEvent>> GetHistoryAsync(string entityType, int entityId) =>
        QueryAsync<WorkflowEvent>("dbo.uspGetWorkflowHistory", new { entityType, entityId });

    public Task ChangeAsync(string entityType, int entityId, WorkflowChangeForm form) =>
        DbErrors.Translate(async () =>
        {
            await using var connection = await Connections.OpenAsync();
            return await connection.ExecuteAsync("dbo.uspChangeApplicationWorkflow", new
            {
                entityType, entityId, form.Action, form.ExpectedStatusCode, form.ExpectedPaused,
                reason = string.IsNullOrWhiteSpace(form.Reason) ? null : form.Reason.Trim(),
            }, commandType: CommandType.StoredProcedure);
        });
}

public sealed class LicenseSave
{
    public int? LicenseId { get; set; }
    public string? LicenseNumber { get; set; }
    public string? InitialStatusCode { get; set; }
    public string CompanyName { get; set; } = "";
    public int? ControlNumber { get; set; }
    public bool UpdateLicenseeSsn { get; set; }
    public byte[]? LicenseeSsnCipher { get; set; }
    public string? LicenseeSsnLast4 { get; set; }
    public string? FederalTaxId { get; set; }
    public DateTime? ApplicationDate { get; set; }
    public DateTime? ExpirationDate { get; set; }
    public bool UpdateExpirationDate { get; set; }
    public Guid? SubmissionKey { get; set; }
}

public sealed class LicenseRepository(ISqlConnectionFactory c) : RepositoryBase(c)
{
    public Task<List<RecentRecord>> GetRecentAsync() =>
        QueryAsync<RecentRecord>("dbo.uspGetRecentRecords", new { entityType = "LICENSE" });

    public async Task<PagedResult<LicenseListItem>> SearchAsync(SearchQuery q, string? statusCode,
        DateTime? appliedFrom = null, DateTime? appliedThrough = null)
    {
        var rows = await QueryAsync<LicenseListItem>("dbo.uspSearchLicenses", new
        {
            searchText = q.SearchText, licenseStatusCode = statusCode, appliedFrom, appliedThrough,
            pageNumber = q.PageNumber, pageSize = q.PageSize, sortBy = q.SortBy ?? "companyName", sortDescending = q.SortDescending,
        });
        return Page(rows, q.PageNumber, q.PageSize, r => r.TotalCount);
    }

    public Task<(LicenseDetail? License, List<WorkflowStep> Steps, List<LicensePermit> Permits)> GetAsync(int licenseId) =>
        QueryMultipleAsync("dbo.uspGetLicense", new { licenseId }, async g => (
            await g.ReadFirstOrDefaultAsync<LicenseDetail>(),
            (await g.ReadAsync<WorkflowStep>()).AsList(),
            (await g.ReadAsync<LicensePermit>()).AsList()));

    public async Task<byte[]?> GetSsnCipherAsync(int licenseId, SsnRevealQuota quota) =>
        await QuerySingleAsync<byte[]>("dbo.uspGetLicenseSsn", new { licenseId, maxPerHour = quota.PerHour, maxPerDay = quota.PerDay });

    public Task<int> SaveAsync(LicenseSave l) => QuerySingleAsync<int>("dbo.uspSaveLicense", l)!;

    public async Task<(string StatusCode, string? LicenseNumber)> AdvanceAsync(int licenseId, string expectedStatusCode, string? comment) =>
        await QuerySingleAsync<(string, string?)>("dbo.uspAdvanceLicenseStatus", new { licenseId, expectedStatusCode, comment });
}

public sealed class BondSave
{
    public int? BondId { get; set; }
    public string BondNumber { get; set; } = "";
    public int PermitId { get; set; }
    public decimal BondAmount { get; set; }
    public string IssuedBy { get; set; } = "";
    public string BondTypeCode { get; set; } = "SB";
    public string ActionTypeCode { get; set; } = "BOND";
    public DateTime IssueDate { get; set; } = DateTime.Today;
    public string BondStatusCode { get; set; } = "PENDING";
    public string DecisionCode { get; set; } = "UNDER REVIEW";
    public DateTime? ReplacementDueDate { get; set; }
}

public sealed class FinanceRepository(ISqlConnectionFactory c) : RepositoryBase(c)
{
    public async Task<PagedResult<Bond>> SearchBondsAsync(SearchQuery q, string? statusCode, string? bondTypeCode = null,
        string? decisionCode = null, int? countyId = null, int? replacementDays = null)
    {
        var rows = await QueryAsync<Bond>("dbo.uspSearchBonds", new
        {
            searchText = q.SearchText, bondStatusCode = statusCode, bondTypeCode, decisionCode, countyId, replacementDays,
            pageNumber = q.PageNumber, pageSize = q.PageSize, sortBy = q.SortBy ?? "issueDate", sortDescending = q.SortDescending,
        });
        return Page(rows, q.PageNumber, q.PageSize, r => r.TotalCount);
    }

    public Task<int> SaveBondAsync(BondSave b) => QuerySingleAsync<int>("dbo.uspSaveBond", b)!;

    public Task<Bond?> GetBondAsync(int bondId) => QuerySingleAsync<Bond>("dbo.uspSearchBonds", new { bondId });

    public Task<List<FeeReceipt>> GetReceiptsAsync(ReceiptFilters filters, int top = 100) =>
        QueryAsync<FeeReceipt>("dbo.uspGetFeeReceipts", new
        {
            top, searchText = filters.ReceiptQuery, receiptTypeCode = filters.ReceiptType, receiptStatusCode = filters.ReceiptStatus,
            receivedFrom = filters.ReceivedFrom, receivedThrough = filters.ReceivedThrough,
        });

    public Task<FeeReceipt?> GetReceiptAsync(int feeReceiptId) => QuerySingleAsync<FeeReceipt>("dbo.uspGetFeeReceipts", new { feeReceiptId });

    public Task<ReceiptLinksUpdateResult> UpdateReceiptLinksAsync(int feeReceiptId, int? permitId, int? licenseId,
        int? originalPermitId, int? originalLicenseId) =>
        QuerySingleAsync<ReceiptLinksUpdateResult>("dbo.uspUpdateFeeReceiptLinks",
            new { feeReceiptId, permitId, licenseId, originalPermitId, originalLicenseId })!;

    /// <summary>Posts a receipt. A repeated <paramref name="submissionKey"/> returns the receipt the first submission posted.</summary>
    public async Task<ReceiptSaveResult> SaveReceiptAsync(string? receiptNumber, string receiptTypeCode, decimal amount,
        DateTime? receivedDate, int? permitId, int? licenseId, string? notes, Guid submissionKey) =>
        (await QuerySingleAsync<ReceiptSaveResult>("dbo.uspSaveFeeReceipt",
            new { receiptNumber, receiptTypeCode, amount, receivedDate, permitId, licenseId, notes, submissionKey }))!;
}

public sealed record ReceiptSaveResult(int FeeReceiptId, string ReceiptNumber, bool IsDuplicate);
public sealed record ReceiptLinksUpdateResult(string ReceiptNumber, int? PreviousPermitId, int? PreviousLicenseId, bool Changed);

public sealed class ComplianceRepository(ISqlConnectionFactory c) : RepositoryBase(c)
{
    public Task<List<Violation>> GetRecentViolationsAsync() =>
        QueryAsync<Violation>("dbo.uspGetViolations", new { maxRows = 3, latestEntered = true });

    public async Task<PagedResult<Violation>> GetViolationPageAsync(ViolationFilters filters, int pageNumber)
    {
        const int pageSize = 25;
        var rows = await QueryAsync<Violation>("dbo.uspGetViolations", new
        {
            searchText = filters.Q, violationStatusCode = filters.Status, filters.CountyId, filters.IssuedFrom, filters.IssuedThrough,
            deadlineDays = filters.Deadline, maxRows = pageSize, pageNumber,
        });
        return Page(rows, pageNumber, pageSize, r => r.TotalMatches);
    }

    public Task<Violation?> GetViolationAsync(int violationId) =>
        QuerySingleAsync<Violation>("dbo.uspGetViolations", new { violationId });

    public async Task<(int ViolationId, string ViolationNumber)> SaveAsync(int? violationId, string? violationNumber, int permitId, string reason,
        decimal penaltyAmount, DateTime? issuedDate, DateTime? dueDate, string? initialStatusCode = null, Guid? submissionKey = null) =>
        await QuerySingleAsync<(int, string)>("dbo.uspSaveViolation",
            new { violationId, violationNumber, permitId, reason, penaltyAmount, issuedDate, dueDate, initialStatusCode, submissionKey });

    public Task ResolveAsync(int violationId) => DbErrors.Translate(async () =>
    {
        await using var conn = await Connections.OpenAsync();
        await conn.ExecuteAsync("dbo.uspResolveViolation", new { violationId }, commandType: CommandType.StoredProcedure);
    });
}

public sealed class ReportRepository(ISqlConnectionFactory c) : RepositoryBase(c)
{
    public Task<List<MapSite>> GetMapSitesAsync(string? searchText, int? countyId, string? permitTypeCode, string? permitStatusCode) =>
        QueryAsync<MapSite>("dbo.uspGetMapSites", new { searchText, countyId, permitTypeCode, permitStatusCode });

    public Task<(List<ProductionSummary> Production, List<ExpiringPermit> Expiring)> GetSummaryAsync() =>
        QueryMultipleAsync("dbo.uspGetReportSummary", new { expiringWithinDays = 180 }, async g => (
            (await g.ReadAsync<ProductionSummary>()).AsList(),
            (await g.ReadAsync<ExpiringPermit>()).AsList()));
}

public sealed record ActivityQuery(DateTime? FromUtc, DateTime? ToUtc, string? UserName, string? EventType, string? Outcome, string? IpAddress,
    int PageNumber = 1, int PageSize = 50, string? CorrelationId = null, string? ProxyIpAddress = null, string? ActorType = null,
    string? Disclosure = null);

public sealed class AuditRepository(ISqlConnectionFactory c) : RepositoryBase(c)
{
    public async Task<PagedResult<UserActivityRow>> GetActivityAsync(ActivityQuery q)
    {
        var rows = await QueryAsync<UserActivityRow>("logs.uspGetUserActivityPage", new
        {
            fromUtc = q.FromUtc, toUtc = q.ToUtc, userName = q.UserName, eventType = q.EventType, outcome = q.Outcome,
            ipAddress = q.IpAddress, pageNumber = q.PageNumber, pageSize = q.PageSize, correlationId = q.CorrelationId,
            q.ProxyIpAddress, q.ActorType, q.Disclosure,
        });
        return Page(rows, q.PageNumber, q.PageSize, r => r.TotalCount);
    }

    public Task<List<UnusualActivityFinding>> GetUnusualActivityAsync(DateTime sinceUtc) =>
        QueryAsync<UnusualActivityFinding>("logs.uspGetUnusualActivity", new { sinceUtc });

    public Task<List<AuditHealthRow>> GetAuditHealthAsync() => QueryAsync<AuditHealthRow>("logs.uspGetAuditHealth", new { });

    /// <summary>Audit-trail health for the background alert job, which has no signed-in user.</summary>
    public Task<List<AuditHealthRow>> GetAuditHealthForAlertsAsync(CancellationToken ct) =>
        DbErrors.Translate(async () =>
        {
            await using var conn = await Connections.OpenForSystemTaskAsync(SystemTasks.SecurityAlerts, ct);
            return (await conn.QueryAsync<AuditHealthRow>(new CommandDefinition("logs.uspGetAuditHealth", new { },
                commandType: CommandType.StoredProcedure, cancellationToken: ct))).AsList();
        });

    /// <summary>The same findings for the background alert job, which has no signed-in user.</summary>
    public Task<List<UnusualActivityFinding>> GetUnusualActivityForAlertsAsync(DateTime sinceUtc, CancellationToken ct) =>
        DbErrors.Translate(async () =>
        {
            await using var conn = await Connections.OpenForSystemTaskAsync(SystemTasks.SecurityAlerts, ct);
            return (await conn.QueryAsync<UnusualActivityFinding>(new CommandDefinition("logs.uspGetUnusualActivity", new { sinceUtc },
                commandType: CommandType.StoredProcedure, cancellationToken: ct))).AsList();
        });
}

public sealed class UserSave
{
    public int? AppUserId { get; set; }
    public string UserName { get; set; } = "";
    public string DisplayName { get; set; } = "";
    public string Email { get; set; } = "";
    public string? JobTitle { get; set; }
    public string RoleCode { get; set; } = "REVIEWER";
    public bool IsActive { get; set; } = true;
}

/// <summary>Authentication and user administration. Sign-in calls run before a user is in session context, so they
/// open connections with an explicit identity.</summary>
public sealed class AuthRepository(ISqlConnectionFactory c) : RepositoryBase(c)
{
    private async Task<T> Anonymous<T>(Func<IDbConnection, Task<T>> work) => await DbErrors.Translate(async () =>
    {
        await using var conn = await Connections.OpenAsAsync(null, null);
        return await work(conn);
    });

    public Task<LoginUser?> GetUserForLoginAsync(string userName) => Anonymous(conn =>
        conn.QueryFirstOrDefaultAsync<LoginUser>("auth.uspGetUserForLogin", new { userName }, commandType: CommandType.StoredProcedure));

    public Task<(int FailedLoginCount, DateTime? LockoutEndUtc)> RecordLoginFailureAsync(int appUserId, int maxAttempts, int lockoutMinutes) =>
        Anonymous(conn => conn.QuerySingleAsync<(int, DateTime?)>("auth.uspRecordLoginFailure",
            new { appUserId, maxAttempts, lockoutMinutes }, commandType: CommandType.StoredProcedure));

    public Task<Guid> CreateOtpChallengeAsync(Guid challengeToken, LoginUser user, byte[] codeHash, DateTime expiresUtc,
        string? ipAddress, int maxPerHour, bool passwordReset = false) =>
        Anonymous(conn => conn.QuerySingleAsync<Guid>("auth.uspCreateOtpChallenge",
            new
            {
                challengeToken, user.AppUserId, codeHash, expiresUtc, ipAddress, maxPerHour,
                purposeCode = passwordReset ? "PASSWORD_RESET" : "SIGN_IN", expectedPasswordHash = user.PasswordHash,
                expectedEmail = passwordReset ? user.Email : null
            }, commandType: CommandType.StoredProcedure));

    public Task<OtpVerifyResult> VerifyOtpChallengeAsync(Guid challengeToken, byte[] codeHash, int maxAttempts) =>
        Anonymous(conn => conn.QuerySingleAsync<OtpVerifyResult>("auth.uspVerifyOtpChallenge",
            new { challengeToken, codeHash, maxAttempts }, commandType: CommandType.StoredProcedure));

    public Task<PasswordResetResult> CompletePasswordResetAsync(Guid challengeToken, byte[] codeHash, string passwordHash, int maxAttempts) =>
        Anonymous(conn => conn.QuerySingleAsync<PasswordResetResult>("auth.uspCompletePasswordReset",
            new { challengeToken, codeHash, passwordHash, maxAttempts }, commandType: CommandType.StoredProcedure));

    // ---- Server-side sessions (auth.userSession) -----------------------------------------------------------------

    /// <summary>Records a new session. Needs a code verified in the last two minutes, or an active session to replace.</summary>
    public Task StartSessionAsync(string sessionToken, int appUserId, string? replacesSessionToken, Guid? verifiedChallengeToken,
        string? ipAddress, string? userAgent) =>
        Anonymous(conn => conn.ExecuteAsync("auth.uspStartUserSession",
            new { sessionToken, appUserId, replacesSessionToken, verifiedChallengeToken, ipAddress, userAgent }, commandType: CommandType.StoredProcedure));

    public Task EndSessionAsync(string sessionToken, string endReasonCode = "LOGOUT") =>
        Anonymous(conn => conn.ExecuteAsync("auth.uspEndUserSession", new { sessionToken, endReasonCode }, commandType: CommandType.StoredProcedure));

    /// <summary>ACTIVE, ENDED, EXPIRED or USER_INACTIVE; null when the session is unknown.</summary>
    public Task<UserSessionState?> GetSessionStateAsync(string sessionToken, int absoluteLifetimeMinutes) =>
        Anonymous(conn => conn.QueryFirstOrDefaultAsync<UserSessionState>("auth.uspGetUserSessionState",
            new { sessionToken, absoluteLifetimeMinutes }, commandType: CommandType.StoredProcedure));

    /// <summary>Signs a user out everywhere (containment). Needs canManageUsers. Returns the number of sessions ended.</summary>
    public Task<int> EndUserSessionsAsync(int appUserId, string? keepSessionToken) =>
        QuerySingleAsync<int>("auth.uspEndUserSessions", new { appUserId, keepSessionToken });

    public Task<UserPrincipal?> GetPrincipalAsync(int appUserId) => Anonymous(async conn =>
    {
        await using var g = await ((Microsoft.Data.SqlClient.SqlConnection)conn).QueryMultipleAsync("auth.uspGetUserPrincipal",
            new { appUserId }, commandType: CommandType.StoredProcedure);
        var user = await g.ReadFirstOrDefaultAsync<UserPrincipal>();
        if (user is null) return null;
        user.CountyIds = (await g.ReadAsync<int>()).AsList();
        user.Permissions = (await g.ReadAsync<string>()).AsList();
        return user;
    });

    public Task<List<UserListItem>> GetUsersAsync() => QueryAsync<UserListItem>("auth.uspGetUserList");

    public Task<UserSave?> GetUserAsync(int appUserId) => QuerySingleAsync<UserSave>("auth.uspGetUser", new { appUserId });

    public Task<List<RoleItem>> GetRolesAsync() =>
        QueryMultipleAsync("auth.uspGetRoleList", null, async g =>
        {
            var roles = (await g.ReadAsync<RoleItem>()).AsList();
            var byId = roles.ToDictionary(r => r.RoleId);
            foreach (var (roleId, code) in await g.ReadAsync<(int, string)>())
                if (byId.TryGetValue(roleId, out var role)) role.Permissions.Add(code);
            return roles;
        });

    /// <summary>Saves a user. A change of role or active flag ends that user's sessions (except
    /// <paramref name="keepSessionToken"/>); the count is returned. Without manageRoles, only roles within the caller's
    /// own may be assigned (enforced by the procedure).</summary>
    public async Task<(int AppUserId, int SessionsEnded)> SaveUserAsync(UserSave u, string? keepSessionToken) =>
        await QuerySingleAsync<(int, int)>("auth.uspSaveUser", new
        {
            appUserId = u.AppUserId, userName = u.UserName, displayName = u.DisplayName, email = u.Email, jobTitle = u.JobTitle,
            roleCode = u.RoleCode, isActive = u.IsActive, keepSessionToken,
        });

    // ---- Roles (requirements/RBAC.txt): needs manageRoles -----------------------------------------------------------

    public Task<RoleDetail?> GetRoleAsync(int roleId) =>
        QueryMultipleAsync("auth.uspGetRole", new { roleId }, async g =>
        {
            var role = await g.ReadFirstOrDefaultAsync<RoleDetail>();
            if (role is null) return null;
            role.CountyIds = (await g.ReadAsync<int>()).AsList();
            role.Permissions = [.. await g.ReadAsync<string>()];
            return role;
        });

    /// <summary>Saves a role. A change to its permissions or counties ends its users' sessions (except
    /// <paramref name="keepSessionToken"/>).</summary>
    public async Task<(int RoleId, int UserCount, int SessionsEnded)> SaveRoleAsync(RoleDetail r, string? keepSessionToken) =>
        await QuerySingleAsync<(int, int, int)>("auth.uspSaveRole", new
        {
            roleId = r.RoleId == 0 ? (int?)null : r.RoleId, roleCode = r.RoleCode, roleName = r.RoleName, roleDescription = r.RoleDescription,
            seesAllCounties = r.SeesAllCounties, permissionCodesJson = JsonSerializer.Serialize(r.Permissions.Order()),
            countyIdsJson = JsonSerializer.Serialize(r.SeesAllCounties ? new List<int>() : r.CountyIds), keepSessionToken,
        });

    public Task<string?> DeleteRoleAsync(int roleId) => QuerySingleAsync<string>("auth.uspDeleteRole", new { roleId });

    /// <summary>Sets a password and ends every other session of the user (all but <paramref name="keepSessionToken"/>).</summary>
    public Task SetPasswordAsync(int appUserId, string passwordHash, string? keepSessionToken = null) => DbErrors.Translate(async () =>
    {
        await using var conn = await Connections.OpenAsync();
        await conn.ExecuteAsync("auth.uspSetUserPassword", new { appUserId, passwordHash, keepSessionToken }, commandType: CommandType.StoredProcedure);
    });
}

/// <summary>Soft-deletes records (requirements/RBAC.txt, permission 4) through dbo.uspDeleteRecord.</summary>
public sealed class RecordRepository(ISqlConnectionFactory c) : RepositoryBase(c)
{
    /// <summary>The owning module for each record type that dbo.uspDeleteRecord accepts.</summary>
    public static readonly IReadOnlyDictionary<string, string> EntityModules = new Dictionary<string, string>
    {
        ["PERMIT"] = Permissions.Permits, ["ANNUAL_REPORT"] = Permissions.Permits, ["BLAST_RECORD"] = Permissions.Permits,
        ["LICENSE"] = Permissions.Licenses, ["BOND"] = Permissions.Financials, ["RECEIPT"] = Permissions.Financials,
        ["VIOLATION"] = Permissions.Compliance,
    };

    /// <summary>Deletes the record and returns its number or name. Throws the usual data exceptions: not found (or
    /// outside the caller's jurisdiction), not permitted, or a business rule (a missing reason, dependent records).</summary>
    public Task<string?> DeleteAsync(string entityType, int entityId, string reason) =>
        QuerySingleAsync<string>("dbo.uspDeleteRecord", new { entityType, entityId, reason });
}
