using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Smog.Web.Data;
using Smog.Web.Infrastructure.Auditing;
using Smog.Web.Infrastructure.Data;
using Smog.Web.Infrastructure.Security;
using Smog.Web.Infrastructure.Web;
using Smog.Web.Models;

namespace Smog.Web.Controllers;

/// <summary>Financials and bonds: the bond register is an Angular grid; the receipt ledger and its form use htmx.</summary>
[Authorize(Policy = Policies.CanRead), Authorize(Policy = Policies.Financials)]
public sealed class FinancialsController(FinanceRepository finance, LookupRepository lookups, PermitRepository permits, LicenseRepository licenses) : Controller
{
    [HttpGet]
    public async Task<IActionResult> Index(ReceiptFilters filters)
    {
        await LoadReceiptsAsync(filters);
        if (Request.IsHtmx() && Request.Headers["HX-Target"] == "receipt-list") return PartialView("_ReceiptList");
        ViewData["Counties"] = await lookups.GetCountiesAsync();
        return View(new ReceiptForm { ReceivedDate = DateTime.Today });
    }

    [HttpPost, Authorize(Policy = Policies.FinancialsInsert)]
    public async Task<IActionResult> RecordReceipt(ReceiptForm form, ReceiptFilters filters)
    {
        if (ModelState.IsValid)
        {
            try
            {
                if (form.SubmissionKey == Guid.Empty) form.SubmissionKey = Guid.NewGuid(); // a client that sends no key still posts once
                var result = await finance.SaveReceiptAsync(string.IsNullOrWhiteSpace(form.ReceiptNumber) ? null : form.ReceiptNumber.Trim(),
                    form.ReceiptTypeCode, form.Amount!.Value, form.ReceivedDate, form.PermitId, form.LicenseId, form.Notes?.Trim(), form.SubmissionKey);
                HttpContext.Audit(result.IsDuplicate ? ActivityTypes.Request : ActivityTypes.Create, "RECEIPT", result.ReceiptNumber,
                    details: result.IsDuplicate
                        ? $"Repeated submission ignored; receipt {result.ReceiptNumber} was already posted"
                        : $"Posted {ReceiptTypes.Name(form.ReceiptTypeCode)} {form.Amount:C2}");
                ViewData["Flash"] = result.IsDuplicate
                    ? $"Receipt {result.ReceiptNumber} was already posted. The repeated submission was ignored."
                    : $"Receipt {result.ReceiptNumber} posted to the ledger.";
                if (!Request.IsHtmx())
                {
                    TempData["Flash"] = ViewData["Flash"];
                    return RedirectToAction(nameof(Index), filters);
                }
                ModelState.Clear();
                form = new ReceiptForm { ReceivedDate = DateTime.Today };
            }
            catch (BusinessRuleException ex)
            {
                ModelState.AddModelError(string.Empty, ex.Message);
            }
        }
        await LoadReceiptsAsync(filters);
        await LoadReceiptLinkLabelsAsync(form);
        if (Request.IsHtmx()) return PartialView("_Ledger", form);
        ViewData["Counties"] = await lookups.GetCountiesAsync();
        return View(nameof(Index), form);
    }

    [HttpGet, Authorize(Policy = Policies.FinancialsUpdate)]
    public async Task<IActionResult> EditReceiptLinks([FromRoute] int id) => View(ReceiptLinksFor(await GetReceiptAsync(id)));

    [HttpPost, Authorize(Policy = Policies.FinancialsUpdate)]
    public async Task<IActionResult> EditReceiptLinks([FromRoute] int id, EditReceiptLinksForm form)
    {
        form.Receipt = await GetReceiptAsync(id);
        if (ModelState.IsValid)
        {
            try
            {
                var result = await finance.UpdateReceiptLinksAsync(id, form.PermitId, form.LicenseId, form.OriginalPermitId, form.OriginalLicenseId);
                if (result.Changed)
                    HttpContext.Audit(ActivityTypes.Update, "RECEIPT", result.ReceiptNumber,
                        details: $"Receipt links updated. Permit ID {result.PreviousPermitId?.ToString() ?? "none"} to {form.PermitId?.ToString() ?? "none"}. " +
                            $"License ID {result.PreviousLicenseId?.ToString() ?? "none"} to {form.LicenseId?.ToString() ?? "none"}.");

                TempData["ReceiptLinkMessage"] = result.Changed
                    ? $"Links saved for receipt {result.ReceiptNumber}."
                    : $"Receipt {result.ReceiptNumber} already has these links.";
                return RedirectToAction(nameof(Index), "Financials", new { receiptQuery = result.ReceiptNumber }, "ledger-heading");
            }
            catch (ConcurrencyConflictException)
            {
                ModelState.Clear();
                ModelState.AddModelError(string.Empty, "The receipt links changed while you were editing. Review the current links and try again.");
                return View(ReceiptLinksFor(await GetReceiptAsync(id)));
            }
            catch (BusinessRuleException ex)
            {
                ModelState.AddModelError(string.Empty, ex.Message);
            }
        }

        await LoadReceiptLinkLabelsAsync(form);
        return View(form);
    }

    private async Task<FeeReceipt> GetReceiptAsync(int id) =>
        await finance.GetReceiptAsync(id) ?? throw new RecordNotFoundException("Receipt not found.");

    private static EditReceiptLinksForm ReceiptLinksFor(FeeReceipt receipt) => new()
    {
        Receipt = receipt, PermitId = receipt.PermitId, LicenseId = receipt.LicenseId,
        OriginalPermitId = receipt.PermitId, OriginalLicenseId = receipt.LicenseId,
        PermitLabel = receipt.PermitLabel, LicenseLabel = receipt.LicenseLabel,
    };

    private async Task LoadReceiptsAsync(ReceiptFilters filters)
    {
        var receipts = await finance.GetReceiptsAsync(filters);
        if (filters.ReceiptQuery is not null || filters.ReceiptType is not null || filters.ReceiptStatus is not null
            || filters.ReceivedFrom is not null || filters.ReceivedThrough is not null)
            HttpContext.Audit(ActivityTypes.Search, "RECEIPT", details: $"q=\"{filters.ReceiptQuery}\"; {receipts.Count} result(s)", resultCount: receipts.Count);
        ViewData["Receipts"] = receipts;
        ViewData["ReceiptFilters"] = filters;
    }

    private async Task LoadReceiptLinkLabelsAsync(ReceiptLinksForm form)
    {
        if (form.PermitId is { } permitId)
        {
            var (permit, _) = await permits.GetAsync(permitId);
            form.PermitLabel = permit is null ? $"Permit record {permitId}"
                : ReceiptRecordChoice.Describe(permitId, permit.PermitNumber, permit.CommonName, permit.CountyName);
        }

        if (form.LicenseId is { } licenseId)
        {
            var (license, _, _) = await licenses.GetAsync(licenseId);
            form.LicenseLabel = license is null ? $"License record {licenseId}"
                : ReceiptRecordChoice.DescribeLicense(licenseId, license.LicenseNumber, license.CompanyName, license.ControlNumber);
        }
    }

    [HttpGet]
    public async Task<IActionResult> Bond(int? id, int? permitId)
    {
        if (!User.HasPermission(id is null ? Permissions.FinancialsInsert : Permissions.FinancialsUpdate)) return Forbid();
        await LoadBondFormDataAsync();
        if (id is null) return View(new BondForm { PermitId = permitId });

        var bond = await finance.GetBondAsync(id.Value) ?? throw new RecordNotFoundException("Bond not found.");
        return View(new BondForm
        {
            BondId = bond.BondId, BondNumber = bond.BondNumber, PermitId = bond.PermitId, BondAmount = bond.BondAmount, IssuedBy = bond.IssuedBy,
            BondTypeCode = bond.BondTypeCode, ActionTypeCode = bond.ActionTypeCode, IssueDate = bond.IssueDate, BondStatusCode = bond.BondStatusCode,
            DecisionCode = bond.DecisionCode, ReplacementDueDate = bond.ReplacementDueDate,
        });
    }

    [HttpPost]
    public async Task<IActionResult> SaveBond(BondForm form)
    {
        if (!User.HasPermission(form.BondId is null ? Permissions.FinancialsInsert : Permissions.FinancialsUpdate)) return Forbid();
        if (!BondCodes.Types.ContainsKey(form.BondTypeCode)) ModelState.AddModelError(nameof(form.BondTypeCode), "Choose a bond type.");
        if (!ModelState.IsValid)
        {
            await LoadBondFormDataAsync();
            return View("Bond", form);
        }
        try
        {
            var id = await finance.SaveBondAsync(new BondSave
            {
                BondId = form.BondId, BondNumber = form.BondNumber.Trim(), PermitId = form.PermitId!.Value, BondAmount = form.BondAmount!.Value,
                IssuedBy = form.IssuedBy.Trim(), BondTypeCode = form.BondTypeCode, ActionTypeCode = form.ActionTypeCode,
                IssueDate = form.IssueDate!.Value, BondStatusCode = form.BondStatusCode, DecisionCode = form.DecisionCode,
                ReplacementDueDate = form.ReplacementDueDate,
            });
            HttpContext.Audit(form.BondId is null ? ActivityTypes.Create : ActivityTypes.Update, "BOND", id,
                details: $"Bond {form.BondNumber}: {form.BondStatusCode}, {form.DecisionCode}");
            TempData["Flash"] = $"Bond {form.BondNumber} saved.";
            return RedirectToAction(nameof(Index));
        }
        catch (BusinessRuleException ex)
        {
            ModelState.AddModelError(string.Empty, ex.Message);
            await LoadBondFormDataAsync();
            return View("Bond", form);
        }
    }

    private async Task LoadBondFormDataAsync() =>
        ViewData["Permits"] = (await permits.SearchAsync(new SearchQuery(null, 1, 500), null, null, null)).Items;
}
