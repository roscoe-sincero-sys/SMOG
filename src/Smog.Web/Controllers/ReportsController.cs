using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Smog.Web.Data;
using Smog.Web.Infrastructure.Security;
using Smog.Web.Models;

namespace Smog.Web.Controllers;

[Authorize(Policy = Policies.CanRead), Authorize(Policy = Policies.Analytics)]
public sealed class ReportsController(ReportRepository reports, LookupRepository lookups) : Controller
{
    [HttpGet]
    public async Task<IActionResult> Index(string? q, int? countyId, string? type, string? status, short? year)
    {
        var (production, expiring) = await reports.GetSummaryAsync();
        ViewData["ReportYears"] = production.Select(r => r.ReportYear).Distinct().OrderDescending().ToArray();
        ViewData["ReportYear"] = year;
        ViewData["Production"] = year is null ? production : production.Where(r => r.ReportYear == year).ToList();
        ViewData["Expiring"] = expiring;
        ViewData["Lookups"] = await lookups.GetAsync();
        ViewData["Query"] = q?.Trim();
        ViewData["CountyId"] = countyId;
        ViewData["Type"] = type;
        ViewData["Status"] = status;
        return View(await reports.GetMapSitesAsync(q, countyId, type, status));
    }
}

[Authorize(Policy = Policies.Dictionary)]
public sealed class DictionaryController(LookupRepository lookups) : Controller
{
    [HttpGet]
    public async Task<IActionResult> Index(string? q, string? key)
    {
        q = q?.Trim();
        ViewData["Query"] = q;
        ViewData["Key"] = key;
        var columns = await lookups.GetDataDictionaryAsync();
        return View(columns.Where(c => (string.IsNullOrEmpty(q) || $"{c.SchemaName}.{c.TableName}".Contains(q, StringComparison.OrdinalIgnoreCase)
                || c.ColumnName.Contains(q, StringComparison.OrdinalIgnoreCase)
                || c.TableDescription?.Contains(q, StringComparison.OrdinalIgnoreCase) == true
                || c.ColumnDescription?.Contains(q, StringComparison.OrdinalIgnoreCase) == true)
            && (key is null || (key == "pk" && c.IsPrimaryKey) || (key == "fk" && c.ReferencesTable is not null))).ToList());
    }
}

[Authorize(Policy = Policies.CanViewAudit)]
public sealed class AuditController(AuditRepository audit) : Controller
{
    [HttpGet]
    public IActionResult Index() => View();

    /// <summary>Unusual-activity findings, loaded by htmx and refreshed when the window changes.</summary>
    [HttpGet]
    public async Task<IActionResult> Unusual(int days = 7)
    {
        days = Math.Clamp(days, 1, 90);
        ViewData["Days"] = days;
        var since = DateTime.UtcNow.AddDays(-days);
        // Audit-logging health problems are listed first: they say how far the rest of the list can be trusted.
        var findings = AuditHealthRow.ToFindings(await audit.GetAuditHealthAsync(), since);
        findings.AddRange(await audit.GetUnusualActivityAsync(since));
        return PartialView("_Unusual", findings);
    }
}
