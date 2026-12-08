using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using Smog.Web.Data;
using Smog.Web.Infrastructure.Auditing;
using Smog.Web.Infrastructure.Data;
using Smog.Web.Infrastructure.Security;
using Smog.Web.Infrastructure.Web;
using Smog.Web.Models;

namespace Smog.Web.Controllers;

/// <summary>Recent notices, a paged notice register, and compliance verification.</summary>
[Authorize(Policy = Policies.CanRead), Authorize(Policy = Policies.Compliance)]
public sealed class ComplianceController(ComplianceRepository compliance, PermitRepository permits, LookupRepository lookups) : Controller
{
    [HttpGet, EnableRateLimiting(RateLimits.Reads)]
    public async Task<IActionResult> Index(ViolationFilters filters, int pageNumber = 1)
    {
        var model = await LoadListAsync(filters, pageNumber);
        HttpContext.Activity().ResultCount = model.Recent.Count + model.Grid.Items.Count;
        if (filters.IsFiltered)
            HttpContext.Audit(ActivityTypes.Search, "VIOLATION", details: $"q=\"{filters.Q}\"; {model.Grid.TotalCount} match(es)",
                resultCount: model.Grid.Items.Count);
        if (Request.IsHtmx() && Request.Headers["HX-Target"] == "compliance-notices")
        {
            if (model.Grid.PageNumber != pageNumber)
                Response.Headers["HX-Push-Url"] = Url.Action(nameof(Index), filters.RouteValues(model.Grid.PageNumber));
            return PartialView("_ViolationList", model);
        }
        if (model.Grid.PageNumber != pageNumber)
            return RedirectToAction(nameof(Index), filters.RouteValues(model.Grid.PageNumber));
        return View(model);
    }

    [HttpPost, Authorize(Policy = Policies.ComplianceUpdate)]
    public async Task<IActionResult> Resolve(int id, ViolationFilters filters, int pageNumber = 1, bool fromGrid = false)
    {
        await compliance.ResolveAsync(id);
        HttpContext.Audit(ActivityTypes.StatusChange, "VIOLATION", id, details: "Compliance verified; violation resolved");
        var violation = await compliance.GetViolationAsync(id) ?? throw new RecordNotFoundException("Violation not found.");
        var message = $"Violation {violation.ViolationNumber} closed.";
        if (Request.IsHtmx())
        {
            ViewData["Flash"] = message;
            var model = await LoadListAsync(filters, pageNumber);
            if (model.Grid.PageNumber != pageNumber)
                Response.Headers["HX-Replace-Url"] = Url.Action(nameof(Index), filters.RouteValues(model.Grid.PageNumber));
            return PartialView("_ViolationList", model);
        }
        TempData["Flash"] = message;
        return RedirectToAction(nameof(Index), "Compliance", filters.RouteValues(pageNumber), fromGrid ? "all-notices" : "recent-notices");
    }

    private async Task<ViolationListModel> LoadListAsync(ViolationFilters filters, int pageNumber)
    {
        var q = filters.Q?.Trim();
        filters.Q = string.IsNullOrEmpty(q) ? null : q[..Math.Min(q.Length, 100)];
        var grid = await compliance.GetViolationPageAsync(filters, Math.Max(pageNumber, 1));
        if (grid.PageNumber > 1 && grid.Items.Count == 0)
            grid = await compliance.GetViolationPageAsync(filters, 1);
        var recent = await compliance.GetRecentViolationsAsync();
        var counties = User.VisibleCounties(await lookups.GetCountiesAsync());
        return new ViolationListModel(filters, recent, grid, counties);
    }

    [HttpGet, Authorize(Policy = Policies.ComplianceInsert)]
    public async Task<IActionResult> Create(int? permitId)
    {
        var form = new ViolationForm { PermitId = permitId };
        await LoadPermitLabelAsync(form);
        return View(form);
    }

    [HttpPost, Authorize(Policy = Policies.ComplianceInsert)]
    public async Task<IActionResult> Create(ViolationForm form)
    {
        if (ModelState.IsValid)
        {
            try
            {
                var (id, number) = await compliance.SaveAsync(null, null, form.PermitId!.Value, form.Reason.Trim(), form.PenaltyAmount ?? 0,
                    form.IssuedDate, form.DueDate, submissionKey: form.SubmissionKey);
                HttpContext.Audit(ActivityTypes.Create, "VIOLATION", id, details: $"Issued {number} against permit {form.PermitId}");
                TempData["Flash"] = $"Notice of violation {number} issued.";
                return RedirectToAction(nameof(Index));
            }
            catch (BusinessRuleException ex)
            {
                ModelState.AddModelError(string.Empty, ex.Message);
            }
        }
        await LoadPermitLabelAsync(form);
        return View(form);
    }

    private async Task LoadPermitLabelAsync(ViolationForm form)
    {
        if (form.PermitId is not int id) return;
        var (permit, _) = await permits.GetAsync(id);
        if (permit is not null)
            form.PermitLabel = $"{ReceiptRecordChoice.Describe(id, permit.PermitNumber, permit.CommonName, permit.CountyName)} · {permit.StatusName}";
    }
}
