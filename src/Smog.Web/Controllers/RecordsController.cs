using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Smog.Web.Data;
using Smog.Web.Infrastructure.Auditing;
using Smog.Web.Infrastructure.Data;
using Smog.Web.Infrastructure.Security;

namespace Smog.Web.Controllers;

/// <summary>
/// Soft-deletes records (requirements/RBAC.txt, permission 4): permits, licenses, bonds, violations, receipts, annual
/// reports and blast records. A reason is required and kept in dbo.recordDeletion. dbo.uspDeleteRecord checks the
/// permission again, applies row-level security, and refuses a permit or license that still has dependent records.
/// </summary>
[Authorize(Policy = Policies.CanRead)]
public sealed class RecordsController(RecordRepository records) : Controller
{
    [HttpPost]
    public async Task<IActionResult> Delete(string entityType, int id, string? reason, string? returnUrl, string? afterUrl)
    {
        var back = Safe(returnUrl);
        if (string.IsNullOrEmpty(entityType) || !RecordRepository.EntityModules.TryGetValue(entityType, out var module)) return BadRequest();
        if (!User.HasPermission(Permissions.ForRecordAction(module, Permissions.Delete))) return Forbid();

        // The reason is free text: cleaned like every audit value (no control characters, nothing SSN-shaped).
        var cleaned = AuditText.Clean(reason?.Trim(), 500);
        if (string.IsNullOrWhiteSpace(cleaned) || cleaned.Length < 5)
        {
            TempData["FlashError"] = "Give a reason for the deletion (at least 5 characters).";
            return LocalRedirect(back);
        }

        try
        {
            var label = await records.DeleteAsync(entityType, id, cleaned);
            HttpContext.Audit(ActivityTypes.Delete, entityType, id, details: $"Deleted {label}. Reason: {cleaned}");
            TempData["Flash"] = $"{label} deleted.";
            return LocalRedirect(Safe(afterUrl, back));
        }
        catch (BusinessRuleException ex)
        {
            HttpContext.Audit(ActivityTypes.Delete, entityType, id, outcome: ActivityOutcomes.Failure,
                reasonCode: ReasonCodes.BusinessRule, details: ex.Message);
            TempData["FlashError"] = ex.Message;
            return LocalRedirect(back);
        }
    }

    private string Safe(string? url, string fallback = "/") => !string.IsNullOrEmpty(url) && Url.IsLocalUrl(url) ? url : fallback;
}
