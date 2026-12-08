using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using Smog.Web.Data;
using Smog.Web.Infrastructure.Auditing;
using Smog.Web.Infrastructure.Security;
using Smog.Web.Infrastructure.Web;
using Smog.Web.Models;

namespace Smog.Web.Controllers.Api;

/// <summary>
/// JSON endpoints behind the Angular data grids. Read-only (GET), so they need no antiforgery token; authentication is
/// the same cookie as the rest of the site, and row-level security applies through the stored procedures.
/// </summary>
[ApiController]
[Route("api")]
[EnableRateLimiting(RateLimits.Reads)] // per-user cap on bulk reads
public sealed class GridApiController(PermitRepository permits, LicenseRepository licenses, FinanceRepository finance, AuditRepository audit)
    : ControllerBase
{
    [HttpGet("permits"), Authorize(Policy = Policies.CanRead), Authorize(Policy = Policies.Permits)]
    public async Task<PagedResult<PermitListItem>> Permits(string? q, string? status, int? countyId, string? type, int? reviewerId, int? expiration,
        int page = 1, int pageSize = 25, string? sort = null, bool desc = false, string? recordView = null)
    {
        AuditSearch("PERMIT", q);
        return Counted(await permits.SearchAsync(new SearchQuery(Clean(q), Math.Max(page, 1), Math.Clamp(pageSize, 1, 100), sort, desc),
            Clean(status), countyId, Clean(type), reviewerId, expiration, Clean(recordView)));
    }

    [HttpGet("licenses"), Authorize(Policy = Policies.CanRead), Authorize(Policy = Policies.Licenses)]
    public async Task<PagedResult<LicenseListItem>> Licenses(string? q, string? status, DateTime? appliedFrom, DateTime? appliedThrough,
        int page = 1, int pageSize = 25, string? sort = null, bool desc = false)
    {
        AuditSearch("LICENSE", q);
        return Counted(await licenses.SearchAsync(new SearchQuery(Clean(q), Math.Max(page, 1), Math.Clamp(pageSize, 1, 100), sort, desc),
            Clean(status), appliedFrom, appliedThrough));
    }

    [HttpGet("bonds"), Authorize(Policy = Policies.CanRead), Authorize(Policy = Policies.Financials)]
    public async Task<PagedResult<Bond>> Bonds(string? q, string? status, string? bondType, string? decision, int? countyId, int? replacementDue,
        int page = 1, int pageSize = 25, string? sort = null, bool desc = false)
    {
        AuditSearch("BOND", q);
        return Counted(await finance.SearchBondsAsync(new SearchQuery(Clean(q), Math.Max(page, 1), Math.Clamp(pageSize, 1, 100), sort, desc),
            Clean(status), Clean(bondType), Clean(decision), countyId, replacementDue));
    }

    [HttpGet("activity"), Authorize(Policy = Policies.CanViewAudit)]
    public async Task<PagedResult<UserActivityRow>> Activity(DateTime? fromUtc, DateTime? toUtc, DateOnly? fromDate, DateOnly? throughDate,
        string? user, string? eventType, string? outcome, string? ip, string? proxyIp, string? reference, string? actorType, string? disclosure,
        int page = 1, int pageSize = 50)
    {
        if (fromDate is { } from) fromUtc = Fmt.EasternMidnightUtc(from);
        if (throughDate is { } through && through < DateOnly.MaxValue) toUtc = Fmt.EasternMidnightUtc(through.AddDays(1));
        HttpContext.Audit(ActivityTypes.Search, "AUDIT_LOG",
            details: $"Audit log viewed (user={user}, event={eventType}, outcome={outcome}, ip={ip}, proxy={proxyIp}, reference={reference}, actor={actorType}, disclosure={disclosure})");
        return Counted(await audit.GetActivityAsync(new ActivityQuery(fromUtc, toUtc, Clean(user), Clean(eventType), Clean(outcome), Clean(ip),
            Math.Max(page, 1), Math.Clamp(pageSize, 1, 200), Clean(reference), Clean(proxyIp), Clean(actorType), Clean(disclosure))));
    }

    [HttpGet("receipt-records/{kind}"), Authorize(Policy = Policies.CanRead), Authorize(Policy = Policies.Financials)]
    public async Task<ActionResult<PagedResult<ReceiptRecordChoice>>> ReceiptRecords(string kind, string? q, int page = 1)
    {
        if (!User.HasPermission(Permissions.FinancialsInsert) && !User.HasPermission(Permissions.FinancialsUpdate)) return Forbid();
        if (kind is not ("permit" or "license")) return NotFound();

        const int pageSize = 12;
        q = Clean(q);
        page = Math.Clamp(page, 1, int.MaxValue / pageSize);
        if (q is not { Length: >= 2 })
            return new PagedResult<ReceiptRecordChoice> { Items = [], PageNumber = page, PageSize = pageSize };

        var query = new SearchQuery(q[..Math.Min(q.Length, 100)], page, pageSize);
        AuditSearch(kind == "permit" ? "PERMIT" : "LICENSE", query.SearchText);
        return kind == "permit"
            ? await PermitChoicesAsync(query)
            : Choices(await licenses.SearchAsync(query, null), l =>
                new ReceiptRecordChoice(l.LicenseId, ReceiptRecordChoice.DescribeLicense(l.LicenseId, l.LicenseNumber, l.CompanyName, l.ControlNumber)));
    }

    [HttpGet("notice-permits"), Authorize(Policy = Policies.ComplianceInsert)]
    public async Task<PagedResult<ReceiptRecordChoice>> NoticePermits(string? q, int page = 1)
    {
        const int pageSize = 12;
        q = Clean(q);
        page = Math.Clamp(page, 1, int.MaxValue / pageSize);
        if (q is not { Length: >= 2 })
            return new PagedResult<ReceiptRecordChoice> { Items = [], PageNumber = page, PageSize = pageSize };

        var query = new SearchQuery(q[..Math.Min(q.Length, 100)], page, pageSize);
        AuditSearch("PERMIT", query.SearchText);
        return await PermitChoicesAsync(query);
    }

    private async Task<PagedResult<ReceiptRecordChoice>> PermitChoicesAsync(SearchQuery query) =>
        Choices(await permits.SearchAsync(query, null, null, null), p =>
        {
            var name = ReceiptRecordChoice.Describe(p.PermitId, p.PermitNumber, p.CommonName, p.CountyName);
            return new ReceiptRecordChoice(p.PermitId,
                $"{name} · {ApplicationTypes.Name(p.ApplicationTypeCode)} · {p.StatusName} · {Fmt.Date(p.ActualEndDate ?? p.ExpirationDate)}");
        });

    private PagedResult<ReceiptRecordChoice> Choices<T>(PagedResult<T> result, Func<T, ReceiptRecordChoice> choice) =>
        Counted(new PagedResult<ReceiptRecordChoice>
        {
            Items = result.Items.Select(choice).ToArray(), TotalCount = result.TotalCount, PageNumber = result.PageNumber, PageSize = result.PageSize,
        });

    private void AuditSearch(string entity, string? q)
    {
        if (!string.IsNullOrWhiteSpace(q))
            HttpContext.Audit(ActivityTypes.Search, entity, details: $"q=\"{(q.Length > 100 ? q[..100] : q)}\"");
    }

    /// <summary>Records how many rows the page returned, so bulk reads can be sized from the audit trail.</summary>
    private PagedResult<T> Counted<T>(PagedResult<T> result)
    {
        HttpContext.Activity().ResultCount = result.Items.Count;
        return result;
    }

    private static string? Clean(string? s) => string.IsNullOrWhiteSpace(s) ? null : s.Trim();
}
