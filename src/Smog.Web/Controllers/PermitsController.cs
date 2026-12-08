using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Smog.Web.Data;
using Smog.Web.Infrastructure.Auditing;
using Smog.Web.Infrastructure.Data;
using Smog.Web.Infrastructure.Security;
using Smog.Web.Infrastructure.Web;
using Smog.Web.Models;

namespace Smog.Web.Controllers;

/// <summary>
/// Permits. The list is an Angular grid (data-heavy: search, filters, sorting, paging) fed by /api/permits; the
/// detail page is server-rendered Razor with htmx for tabs, workflow actions and inline forms.
/// </summary>
[Authorize(Policy = Policies.CanRead), Authorize(Policy = Policies.Permits)]
public sealed class PermitsController(PermitRepository permits, WorkflowRepository workflow, TermRepository terms, LookupRepository lookups, IPiiProtector pii, ICurrentUser user,
    IConfiguration configuration) : Controller
{
    [HttpGet]
    public async Task<IActionResult> Index()
    {
        ViewData["Lookups"] = await lookups.GetAsync();
        return View(await permits.GetRecentAsync());
    }

    [HttpGet]
    public async Task<IActionResult> Details(int id, string tab = "general")
    {
        var model = await LoadAsync(id, tab);
        HttpContext.Audit(ActivityTypes.PageView, "PERMIT", id, details: $"Viewed permit {model.Permit.DisplayNumber}",
            disclosure: model.ActiveTab == "owner" && model.Permit.OwnerSsnLast4 is not null ? Disclosures.Masked : null);
        return View(model);
    }

    [HttpGet, Authorize(Policy = Policies.PermitsInsert)]
    public Task<IActionResult> FollowUp(int? licenseeId, int? sourceId) =>
        FollowUpViewAsync(new FollowUpForm { LicenseeId = licenseeId, SourceId = sourceId });

    [HttpPost, Authorize(Policy = Policies.PermitsInsert)]
    public async Task<IActionResult> FollowUp(FollowUpForm form)
    {
        if (form.LicenseeId is null) ModelState.AddModelError(nameof(form.LicenseeId), "Select the current licensee.");
        if (ModelState.IsValid)
        {
            try
            {
                var id = await terms.StartAsync("PERMIT", form);
                HttpContext.Audit(ActivityTypes.Create, "PERMIT", id, details: $"{ApplicationTypes.Name(form.ApplicationTypeCode)} application created.");
                TempData["Flash"] = $"{ApplicationTypes.Name(form.ApplicationTypeCode)} application created.";
                return RedirectToAction(nameof(Details), new { id });
            }
            catch (BusinessRuleException ex)
            {
                ModelState.AddModelError(string.Empty, ex.Message);
            }
        }
        return await FollowUpViewAsync(form);
    }

    private async Task<IActionResult> FollowUpViewAsync(FollowUpForm form)
    {
        var (licensees, choices) = await terms.GetChoicesAsync(form.LicenseeId);
        return View("FollowUp", new PermitFollowUpModel(form, licensees, choices));
    }

    [HttpGet]
    public async Task<IActionResult> TermHistory(int id)
    {
        var (permit, _) = await permits.GetAsync(id);
        if (permit is null) throw new RecordNotFoundException("Permit not found.");
        var items = await terms.GetHistoryAsync("PERMIT", id);
        HttpContext.Audit(ActivityTypes.PageView, "PERMIT", id, details: "Viewed permit history");
        return View("TermHistory", new TermHistoryModel("Permits", permit.CommonName, permit.DisplayNumber, id, items));
    }

    [HttpPost, Authorize(Policy = Policies.PermitsUpdate)]
    public async Task<IActionResult> ManageTerm(int id, PermitTermForm form)
    {
        if (!ModelState.IsValid)
        {
            TempData["FlashError"] = "Choose a permit term action and a valid extension date when needed.";
            return RedirectToAction(nameof(Details), new { id });
        }
        await terms.ManagePermitAsync(id, form);
        var message = form.Action switch
        {
            "EXTEND" => "Permit term extended.",
            "TERMINATE" => "Permit terminated.",
            _ => "Permit marked expired.",
        };
        HttpContext.Audit(ActivityTypes.StatusChange, "PERMIT", id, details: message);
        TempData["Flash"] = message;
        return RedirectToAction(nameof(Details), new { id });
    }

    [HttpGet]
    public async Task<IActionResult> PauseHistory(int id)
    {
        var (permit, _) = await permits.GetAsync(id);
        if (permit is null) throw new RecordNotFoundException("Permit not found.");
        var history = await workflow.GetHistoryAsync("PERMIT", id);
        var timing = WorkflowTiming.Calculate(permit.StatusCode, permit.ApplicationReceivedDate, history, DateTime.UtcNow,
            ApplicationTypes.HasTurnaround(permit.ApplicationTypeCode));
        HttpContext.Audit(ActivityTypes.PageView, "PERMIT", id, details: "Viewed pause and restart history");
        return View("PauseHistory", new PauseHistoryModel(permit.CommonName, permit.DisplayNumber,
            Url.Action(nameof(Details), new { id })!, timing));
    }

    [HttpPost, Authorize(Policy = Policies.PermitsUpdate)]
    public async Task<IActionResult> ChangeWorkflow(int id, WorkflowChangeForm form)
    {
        if (!ModelState.IsValid)
        {
            TempData["FlashError"] = ModelState.Values.SelectMany(value => value.Errors).First().ErrorMessage;
            return RedirectToAction(nameof(Details), new { id });
        }
        await workflow.ChangeAsync("PERMIT", id, form);
        HttpContext.Audit(ActivityTypes.StatusChange, "PERMIT", id, details: form.SuccessMessage);
        TempData["Flash"] = form.SuccessMessage;
        return RedirectToAction(nameof(Details), new { id });
    }

    /// <summary>Tab panel content, swapped in by htmx. Falls back to the full page without JavaScript.</summary>
    [HttpGet]
    public async Task<IActionResult> Tab(int id, string tab)
    {
        if (!Request.IsHtmx()) return RedirectToAction(nameof(Details), new { id, tab });
        var model = await LoadAsync(id, tab);
        HttpContext.Audit(ActivityTypes.PageView, "PERMIT", id, details: $"Viewed tab {model.ActiveTab}",
            disclosure: model.ActiveTab == "owner" && model.Permit.OwnerSsnLast4 is not null ? Disclosures.Masked : null);
        return PartialView("_TabPanel", model);
    }

    [HttpPost, Authorize(Policy = Policies.PermitsUpdate)]
    public async Task<IActionResult> Advance(int id, string expectedStatusCode, string? comment)
    {
        var (status, number) = await permits.AdvanceAsync(id, expectedStatusCode, string.IsNullOrWhiteSpace(comment) ? null : comment.Trim());
        HttpContext.Audit(ActivityTypes.StatusChange, "PERMIT", id, details: $"{expectedStatusCode} -> {status}" + (number is null ? "" : $"; number {number}"));
        TempData["Flash"] = status == "FYID" && number is not null ? $"Permit number {number} generated." : "Workflow step completed.";
        if (Request.IsHtmx())
        {
            Response.Headers["HX-Redirect"] = Url.Action(nameof(Details), new { id });
            return NoContent();
        }
        return RedirectToAction(nameof(Details), new { id });
    }

    [HttpPost, Authorize(Policy = Policies.CanRevealPii)]
    public async Task<IActionResult> RevealSsn(int id)
    {
        var cipher = await permits.GetOwnerSsnCipherAsync(id, SsnRevealQuota.From(configuration));
        var value = cipher is null ? null : Ssn.Format(pii.Unprotect(cipher));
        HttpContext.Audit(ActivityTypes.PiiReveal, "PERMIT", id, details: value is null ? "Reveal requested; no owner SSN on file" : "Revealed owner SSN",
            disclosure: value is null ? Disclosures.None : Disclosures.Full);
        return PartialView("_SsnValue", new SsnValueModel("owner-ssn", value, $"/Permits/MaskSsn/{id}"));
    }

    [HttpGet]
    public async Task<IActionResult> MaskSsn(int id)
    {
        var (p, _) = await permits.GetAsync(id);
        if (p is null) throw new RecordNotFoundException("Permit not found.");
        HttpContext.Audit(ActivityTypes.PageView, "PERMIT", id, details: "SSN hidden again", disclosure: p.OwnerSsnLast4 is null ? null : Disclosures.Masked);
        return PartialView("_SsnValue", new SsnValueModel("owner-ssn", null, null, p.OwnerSsnLast4, user.Can(Permissions.RevealPii) ? $"/Permits/RevealSsn/{id}" : null));
    }

    [HttpGet, Authorize(Policy = Policies.PermitsInsert)]
    public async Task<IActionResult> Create()
    {
        ViewData["Lookups"] = await lookups.GetAsync();
        return View("Edit", new PermitEditModel());
    }

    [HttpGet, Authorize(Policy = Policies.PermitsUpdate)]
    public async Task<IActionResult> Edit(int id)
    {
        var (p, _) = await permits.GetAsync(id);
        if (p is null) throw new RecordNotFoundException("Permit not found.");
        ViewData["Lookups"] = await lookups.GetAsync();
        ViewData["PermitNumber"] = p.DisplayNumber;
        HttpContext.Audit(ActivityTypes.PageView, "PERMIT", id, details: $"Opened permit {p.DisplayNumber} for editing",
            disclosure: p.OwnerSsnLast4 is null ? null : Disclosures.Masked);
        return View(new PermitEditModel
        {
            PermitId = p.PermitId, CommonName = p.CommonName, PermitTypeCode = p.PermitTypeCode, LicenseId = p.LicenseId,
            IdentityLocked = p.IdentityLocked, ApplicationTypeCode = p.ApplicationTypeCode, ActualEndDate = p.ActualEndDate,
            CountyId = p.CountyId, ReviewerAppUserId = p.ReviewerAppUserId, Acreage = p.Acreage, NpdesNumber = p.NpdesNumber,
            SicCode = p.SicCode, EffectiveDate = p.EffectiveDate, ExpirationDate = p.ExpirationDate, Latitude = p.Latitude,
            ApplicationReceivedDate = p.ApplicationReceivedDate,
            Longitude = p.Longitude, OwnerFirstName = p.OwnerFirstName, OwnerLastName = p.OwnerLastName, OwnerSsnLast4 = p.OwnerSsnLast4,
            FederalTaxId = p.FederalTaxId, WetlandAcres = p.WetlandAcres, BlastingRequired = p.BlastingRequired,
            ReforestationRequired = p.ReforestationRequired, BondRatePerAcre = p.BondRatePerAcre,
        });
    }

    [HttpPost]
    public async Task<IActionResult> Save(PermitEditModel model)
    {
        if (!MayWrite(model.PermitId is null)) return Forbid();
        if (!ModelState.IsValid)
        {
            ViewData["Lookups"] = await lookups.GetAsync();
            return View("Edit", model);
        }

        var ssn = Ssn.Normalize(model.OwnerSsn);
        try
        {
            var id = await permits.SaveAsync(new PermitSave
            {
                PermitId = model.PermitId, CommonName = model.CommonName.Trim(), PermitTypeCode = model.PermitTypeCode,
                LicenseId = model.LicenseId, CountyId = model.CountyId!.Value, ReviewerAppUserId = model.ReviewerAppUserId,
                Acreage = model.Acreage, NpdesNumber = model.NpdesNumber?.Trim(), SicCode = model.SicCode?.Trim(),
                ApplicationReceivedDate = model.ApplicationReceivedDate, UpdateApplicationReceivedDate = true,
                EffectiveDate = model.EffectiveDate, ExpirationDate = model.ExpirationDate, Latitude = model.Latitude,
                Longitude = model.Longitude, OwnerFirstName = model.OwnerFirstName?.Trim(), OwnerLastName = model.OwnerLastName?.Trim(),
                UpdateOwnerSsn = ssn is not null, OwnerSsnCipher = ssn is null ? null : pii.Protect(ssn), OwnerSsnLast4 = ssn?[^4..],
                FederalTaxId = model.FederalTaxId?.Trim(), WetlandAcres = model.WetlandAcres, BlastingRequired = model.BlastingRequired,
                ReforestationRequired = model.ReforestationRequired, BondRatePerAcre = model.BondRatePerAcre,
                SubmissionKey = model.PermitId is null ? model.SubmissionKey : null,
            });
            HttpContext.Audit(model.PermitId is null ? ActivityTypes.Create : ActivityTypes.Update, "PERMIT", id,
                details: (model.PermitId is null ? "Created permit application" : "Updated permit") + (ssn is null ? "" : "; owner SSN changed"),
                reasonCode: ssn is null ? null : ReasonCodes.SsnChanged);
            TempData["Flash"] = model.PermitId is null ? "Permit application created." : "Permit saved.";
            return RedirectToAction(nameof(Details), new { id });
        }
        catch (BusinessRuleException ex)
        {
            ModelState.AddModelError(string.Empty, ex.Message);
            ViewData["Lookups"] = await lookups.GetAsync();
            return View("Edit", model);
        }
    }

    [HttpPost]
    public async Task<IActionResult> AddAnnualReport(int id, AnnualReportForm form)
    {
        // A report for a year already on file is changed (update), otherwise created (insert); the procedure decides which.
        if (!User.HasPermission(Permissions.PermitsInsert) && !User.HasPermission(Permissions.PermitsUpdate)) return Forbid();
        if (ModelState.IsValid)
        {
            await permits.SaveAnnualReportAsync(id, form.ReportYear!.Value, form.ReceivedDate, form.TonsMined, form.MineralValue,
                form.AcresDisturbed, form.AcresReclaimed, form.Complete ? "COMPLETE" : "RECEIVED");
            HttpContext.Audit(ActivityTypes.Create, "ANNUAL_REPORT", id, details: $"Annual report {form.ReportYear} saved for permit {id}");
            ViewData["Flash"] = $"Annual report for {form.ReportYear} saved.";
        }
        return PartialView("_TabPanel", await LoadAsync(id, "reports"));
    }

    [HttpPost, Authorize(Policy = Policies.PermitsInsert)]
    public async Task<IActionResult> AddBlastRecord(int id, BlastRecordForm form)
    {
        if (ModelState.IsValid)
        {
            await permits.SaveBlastRecordAsync(id, form.BlastLocalDateTime!.Value, form.PpvPrimary, form.PpvSecondary, form.PpvTertiary,
                form.PeakSoundDb, form.BlastLocation?.Trim());
            HttpContext.Audit(ActivityTypes.Create, "BLAST_RECORD", id, details: $"Blast record saved for permit {id}");
            ViewData["Flash"] = "Blast record saved.";
        }
        return PartialView("_TabPanel", await LoadAsync(id, "blasting"));
    }

    /// <summary>Creating needs the insert permission, changing an existing record the update permission (RBAC.txt 2, 3).
    /// The procedures check the same, so this only makes the refusal clean.</summary>
    private bool MayWrite(bool creating) => User.HasPermission(creating ? Permissions.PermitsInsert : Permissions.PermitsUpdate);

    private async Task<PermitDetailViewModel> LoadAsync(int id, string tab)
    {
        var (permit, steps) = await permits.GetAsync(id);
        if (permit is null) throw new RecordNotFoundException("Permit not found.");
        var history = await workflow.GetHistoryAsync("PERMIT", id);
        tab = PermitDetailViewModel.Tabs.Any(t => t.Key == tab) ? tab : "general";
        return new PermitDetailViewModel
        {
            Permit = permit, Steps = steps, ActiveTab = tab,
            CanInsert = user.Can(Permissions.PermitsInsert), CanUpdate = user.Can(Permissions.PermitsUpdate), CanDelete = user.Can(Permissions.PermitsDelete),
            CanApprove = user.Can(Permissions.Approve), CanRevealPii = user.Can(Permissions.RevealPii),
            AnnualReports = tab == "reports" ? await permits.GetAnnualReportsAsync(id) : [],
            BlastRecords = tab == "blasting" ? await permits.GetBlastRecordsAsync(id) : [],
            Bonds = tab == "bonds" ? await permits.GetBondsAsync(id) : [],
            Violations = tab == "bonds" ? await permits.GetViolationsAsync(id) : [],
            History = history, Timing = WorkflowTiming.Calculate(permit.StatusCode, permit.ApplicationReceivedDate, history, DateTime.UtcNow,
                ApplicationTypes.HasTurnaround(permit.ApplicationTypeCode)),
        };
    }
}

public sealed record SsnValueModel(string Id, string? Revealed, string? MaskUrl, string? Last4 = null, string? RevealUrl = null);
