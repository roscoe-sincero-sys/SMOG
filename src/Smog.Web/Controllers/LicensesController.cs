using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Smog.Web.Data;
using Smog.Web.Infrastructure.Auditing;
using Smog.Web.Infrastructure.Data;
using Smog.Web.Infrastructure.Security;
using Smog.Web.Infrastructure.Web;
using Smog.Web.Models;

namespace Smog.Web.Controllers;

/// <summary>Mining operator licenses: Angular grid for the registry, Razor + htmx for the workflow and edit pages.</summary>
[Authorize(Policy = Policies.CanRead), Authorize(Policy = Policies.Licenses)]
public sealed class LicensesController(LicenseRepository licenses, WorkflowRepository workflow, TermRepository terms, LookupRepository lookups, IPiiProtector pii, ICurrentUser user,
    IConfiguration configuration) : Controller
{
    [HttpGet]
    public async Task<IActionResult> Index()
    {
        ViewData["Lookups"] = await lookups.GetAsync();
        return View(await licenses.GetRecentAsync());
    }

    [HttpGet, Authorize(Policy = Policies.LicensesInsert)]
    public async Task<IActionResult> Renew(int id)
    {
        var (license, _, _) = await licenses.GetAsync(id);
        if (license is null) throw new RecordNotFoundException("License not found.");
        if (!license.CanRenew || license.PendingApplicationId is not null)
            throw new BusinessRuleException("Choose a current license without a renewal in progress.");
        return View(new LicenseRenewalModel(new FollowUpForm { SourceId = id }, license));
    }

    [HttpPost, Authorize(Policy = Policies.LicensesInsert)]
    public async Task<IActionResult> Renew(int id, FollowUpForm form)
    {
        var (license, _, _) = await licenses.GetAsync(id);
        if (license is null) throw new RecordNotFoundException("License not found.");
        form.SourceId = id;
        if (ModelState.IsValid)
        {
            try
            {
                var application = await terms.StartAsync("LICENSE", form);
                HttpContext.Audit(ActivityTypes.Create, "LICENSE", application, details: "Renewal application created.");
                TempData["Flash"] = "Renewal application created.";
                return RedirectToAction(nameof(Details), new { id = application });
            }
            catch (BusinessRuleException ex)
            {
                ModelState.AddModelError(string.Empty, ex.Message);
            }
        }
        return View(new LicenseRenewalModel(form, license));
    }

    [HttpGet]
    public async Task<IActionResult> TermHistory(int id)
    {
        var (license, _, _) = await licenses.GetAsync(id);
        if (license is null) throw new RecordNotFoundException("License not found.");
        var items = await terms.GetHistoryAsync("LICENSE", id);
        HttpContext.Audit(ActivityTypes.PageView, "LICENSE", id, details: "Viewed license history");
        return View("TermHistory", new TermHistoryModel("Licenses", license.CompanyName, license.DisplayNumber, id, items));
    }

    [HttpGet]
    public async Task<IActionResult> Details(int id)
    {
        var (license, steps, linked) = await licenses.GetAsync(id);
        if (license is null) throw new RecordNotFoundException("License not found.");
        var history = await workflow.GetHistoryAsync("LICENSE", id);
        HttpContext.Audit(ActivityTypes.PageView, "LICENSE", id, details: $"Viewed license {license.DisplayNumber}",
            disclosure: license.LicenseeSsnLast4 is null ? null : Disclosures.Masked);
        return View(new LicenseDetailViewModel
        {
            License = license, Steps = steps, Permits = linked, History = history,
            Timing = WorkflowTiming.Calculate(license.StatusCode, license.ApplicationDate, history, DateTime.UtcNow),
            CanInsert = user.Can(Permissions.LicensesInsert), CanUpdate = user.Can(Permissions.LicensesUpdate), CanDelete = user.Can(Permissions.LicensesDelete),
            CanApprove = user.Can(Permissions.Approve), CanRevealPii = user.Can(Permissions.RevealPii),
        });
    }

    [HttpGet]
    public async Task<IActionResult> PauseHistory(int id)
    {
        var (license, _, _) = await licenses.GetAsync(id);
        if (license is null) throw new RecordNotFoundException("License not found.");
        var history = await workflow.GetHistoryAsync("LICENSE", id);
        var timing = WorkflowTiming.Calculate(license.StatusCode, license.ApplicationDate, history, DateTime.UtcNow);
        HttpContext.Audit(ActivityTypes.PageView, "LICENSE", id, details: "Viewed pause and restart history");
        return View("PauseHistory", new PauseHistoryModel(license.CompanyName, license.DisplayNumber,
            Url.Action(nameof(Details), new { id })!, timing));
    }

    [HttpPost, Authorize(Policy = Policies.LicensesUpdate)]
    public async Task<IActionResult> ChangeWorkflow(int id, WorkflowChangeForm form)
    {
        if (!ModelState.IsValid)
        {
            TempData["FlashError"] = ModelState.Values.SelectMany(value => value.Errors).First().ErrorMessage;
            return RedirectToAction(nameof(Details), new { id });
        }
        await workflow.ChangeAsync("LICENSE", id, form);
        HttpContext.Audit(ActivityTypes.StatusChange, "LICENSE", id, details: form.SuccessMessage);
        TempData["Flash"] = form.SuccessMessage;
        return RedirectToAction(nameof(Details), new { id });
    }

    [HttpPost, Authorize(Policy = Policies.LicensesUpdate)]
    public async Task<IActionResult> Advance(int id, string expectedStatusCode, string? comment)
    {
        var (status, number) = await licenses.AdvanceAsync(id, expectedStatusCode, string.IsNullOrWhiteSpace(comment) ? null : comment.Trim());
        HttpContext.Audit(ActivityTypes.StatusChange, "LICENSE", id, details: $"{expectedStatusCode} -> {status}" + (number is null ? "" : $"; number {number}"));
        TempData["Flash"] = status == "ASGN" && number is not null ? $"License number {number} assigned." : "Workflow step completed.";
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
        var cipher = await licenses.GetSsnCipherAsync(id, SsnRevealQuota.From(configuration));
        var value = cipher is null ? null : Ssn.Format(pii.Unprotect(cipher));
        HttpContext.Audit(ActivityTypes.PiiReveal, "LICENSE", id, details: value is null ? "Reveal requested; no licensee SSN on file" : "Revealed licensee SSN",
            disclosure: value is null ? Disclosures.None : Disclosures.Full);
        return PartialView("_SsnValue", new SsnValueModel("licensee-ssn", value, $"/Licenses/MaskSsn/{id}"));
    }

    [HttpGet]
    public async Task<IActionResult> MaskSsn(int id)
    {
        var (l, _, _) = await licenses.GetAsync(id);
        if (l is null) throw new RecordNotFoundException("License not found.");
        HttpContext.Audit(ActivityTypes.PageView, "LICENSE", id, details: "SSN hidden again", disclosure: l.LicenseeSsnLast4 is null ? null : Disclosures.Masked);
        return PartialView("_SsnValue", new SsnValueModel("licensee-ssn", null, null, l.LicenseeSsnLast4,
            user.Can(Permissions.RevealPii) ? $"/Licenses/RevealSsn/{id}" : null));
    }

    [HttpGet, Authorize(Policy = Policies.LicensesInsert)]
    public IActionResult Create() => View("Edit", new LicenseEditModel { ApplicationDate = DateTime.Today });

    [HttpGet, Authorize(Policy = Policies.LicensesUpdate)]
    public async Task<IActionResult> Edit(int id)
    {
        var (l, _, _) = await licenses.GetAsync(id);
        if (l is null) throw new RecordNotFoundException("License not found.");
        ViewData["LicenseNumber"] = l.DisplayNumber;
        HttpContext.Audit(ActivityTypes.PageView, "LICENSE", id, details: $"Opened license {l.DisplayNumber} for editing",
            disclosure: l.LicenseeSsnLast4 is null ? null : Disclosures.Masked);
        return View(new LicenseEditModel
        {
            LicenseId = l.LicenseId, CompanyName = l.CompanyName, ControlNumber = l.ControlNumber, LicenseeSsnLast4 = l.LicenseeSsnLast4,
            FederalTaxId = l.FederalTaxId, ApplicationDate = l.ApplicationDate, ExpirationDate = l.ExpirationDate,
        });
    }

    [HttpPost]
    public async Task<IActionResult> Save(LicenseEditModel model)
    {
        if (!User.HasPermission(model.LicenseId is null ? Permissions.LicensesInsert : Permissions.LicensesUpdate)) return Forbid();
        if (!ModelState.IsValid) return View("Edit", model);
        var ssn = Ssn.Normalize(model.LicenseeSsn);
        try
        {
            var id = await licenses.SaveAsync(new LicenseSave
            {
                LicenseId = model.LicenseId, CompanyName = model.CompanyName.Trim(), ControlNumber = model.ControlNumber,
                UpdateLicenseeSsn = ssn is not null, LicenseeSsnCipher = ssn is null ? null : pii.Protect(ssn), LicenseeSsnLast4 = ssn?[^4..],
                FederalTaxId = model.FederalTaxId?.Trim(), ApplicationDate = model.ApplicationDate,
                ExpirationDate = model.ExpirationDate, UpdateExpirationDate = true,
                SubmissionKey = model.LicenseId is null ? model.SubmissionKey : null,
            });
            HttpContext.Audit(model.LicenseId is null ? ActivityTypes.Create : ActivityTypes.Update, "LICENSE", id,
                details: (model.LicenseId is null ? "Created license application" : "Updated license") + (ssn is null ? "" : "; licensee SSN changed"),
                reasonCode: ssn is null ? null : ReasonCodes.SsnChanged);
            TempData["Flash"] = model.LicenseId is null ? "License application created." : "License saved.";
            return RedirectToAction(nameof(Details), new { id });
        }
        catch (BusinessRuleException ex)
        {
            ModelState.AddModelError(string.Empty, ex.Message);
            return View("Edit", model);
        }
    }
}
