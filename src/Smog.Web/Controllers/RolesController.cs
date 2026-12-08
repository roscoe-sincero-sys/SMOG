using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Smog.Web.Data;
using Smog.Web.Infrastructure.Auditing;
using Smog.Web.Infrastructure.Data;
using Smog.Web.Infrastructure.Security;
using Smog.Web.Models;

namespace Smog.Web.Controllers;

/// <summary>
/// Roles: each role is built from permissions in the catalog (auth.permission: record actions, screens and special
/// actions) and a jurisdiction, and is attached to users on the Users screen. Needs "Roles" (manageRoles).
/// auth.uspSaveRole and auth.uspDeleteRole check it again, end the sessions of a changed role's users, and refuse to
/// leave nobody able to manage roles. The form and the role table are built from the catalog, so a new module appears
/// on them as soon as its catalog row exists.
/// </summary>
[Authorize(Policy = Policies.CanManageRoles)]
public sealed class RolesController(AuthRepository auth, LookupRepository lookups, PermissionCatalog catalog, ICurrentUser currentUser) : Controller
{
    [HttpGet]
    public async Task<IActionResult> Index(string? q, string? permission, string? scope)
    {
        q = q?.Trim();
        ViewData["Catalog"] = await catalog.GetAsync();
        ViewData["Query"] = q;
        ViewData["Permission"] = permission;
        ViewData["Scope"] = scope;
        var roles = await auth.GetRolesAsync();
        return View(roles.Where(r => (string.IsNullOrEmpty(q) || r.RoleName.Contains(q, StringComparison.OrdinalIgnoreCase)
                || r.RoleCode.Contains(q, StringComparison.OrdinalIgnoreCase))
            && (permission is null || r.Permissions.Contains(permission))
            && (scope is null || r.SeesAllCounties == (scope == "all"))).ToList());
    }

    [HttpGet]
    public async Task<IActionResult> Edit(int? id)
    {
        await LoadCountiesAsync();
        if (id is null) return View(new RoleEditModel { PermissionCodes = [Permissions.Read] });
        var r = await auth.GetRoleAsync(id.Value) ?? throw new RecordNotFoundException("Role not found.");
        return View(ToForm(r));
    }

    [HttpPost]
    public async Task<IActionResult> Edit(RoleEditModel model)
    {
        if (!model.SeesAllCounties && model.CountyIds.Count == 0)
            ModelState.AddModelError(nameof(model.CountyIds), "Choose all counties, or at least one county.");
        var known = (await catalog.GetAsync()).Select(p => p.PermissionCode).ToHashSet(StringComparer.Ordinal);
        if (model.PermissionCodes.Any(code => !known.Contains(code)))
            ModelState.AddModelError(nameof(model.PermissionCodes), "A permission is no longer available. Reopen the role and review its access.");
        var previous = model.RoleId is int idToEdit
            ? await auth.GetRoleAsync(idToEdit) ?? throw new RecordNotFoundException("Role not found.")
            : null;
        model.UserCount = previous?.UserCount ?? 0;
        if (!ModelState.IsValid)
        {
            await LoadCountiesAsync();
            return View(model);
        }

        try
        {
            var role = new RoleDetail
            {
                RoleId = model.RoleId ?? 0, RoleCode = model.RoleCode.Trim().ToUpperInvariant(), RoleName = model.RoleName.Trim(),
                RoleDescription = string.IsNullOrWhiteSpace(model.RoleDescription) ? null : model.RoleDescription.Trim(),
                SeesAllCounties = model.SeesAllCounties, CountyIds = model.SeesAllCounties ? [] : model.CountyIds,
                Permissions = [.. model.PermissionCodes],
            };
            var (id, userCount, sessionsEnded) = await auth.SaveRoleAsync(role, keepSessionToken: currentUser.SessionId);
            HttpContext.Audit(ActivityTypes.RoleAdmin, "ROLE", id,
                details: $"{(previous is null ? "Created" : "Updated")} role {role.RoleCode}: {await DescribeChangeAsync(previous, role)}; " +
                         $"{userCount} user(s) hold it; {sessionsEnded} session(s) ended");
            TempData["Flash"] = sessionsEnded > 0
                ? $"Role {role.RoleName} saved. Its access changed, so its users were signed out ({sessionsEnded} session(s))."
                : $"Role {role.RoleName} saved.";
            return RedirectToAction(nameof(Index));
        }
        catch (BusinessRuleException ex)
        {
            HttpContext.Audit(ActivityTypes.RoleAdmin, "ROLE", model.RoleId, outcome: ActivityOutcomes.Failure,
                reasonCode: ReasonCodes.BusinessRule, details: $"Role {model.RoleCode} not saved: {ex.Message}");
            ModelState.AddModelError(string.Empty, ex.Message);
            await LoadCountiesAsync();
            return View(model);
        }
    }

    [HttpPost]
    public async Task<IActionResult> Delete(int id)
    {
        try
        {
            var code = await auth.DeleteRoleAsync(id);
            HttpContext.Audit(ActivityTypes.RoleAdmin, "ROLE", id, details: $"Deleted role {code}");
            TempData["Flash"] = $"Role {code} deleted.";
            return RedirectToAction(nameof(Index));
        }
        catch (BusinessRuleException ex)
        {
            HttpContext.Audit(ActivityTypes.RoleAdmin, "ROLE", id, outcome: ActivityOutcomes.Failure,
                reasonCode: ReasonCodes.BusinessRule, details: $"Role not deleted: {ex.Message}");
            TempData["FlashError"] = ex.Message;
            return RedirectToAction(nameof(Edit), new { id });
        }
    }

    private static RoleEditModel ToForm(RoleDetail r) => new()
    {
        RoleId = r.RoleId, RoleCode = r.RoleCode, RoleName = r.RoleName, RoleDescription = r.RoleDescription, UserCount = r.UserCount,
        SeesAllCounties = r.SeesAllCounties, CountyIds = r.CountyIds, PermissionCodes = [.. r.Permissions],
    };

    /// <summary>"+Soft-delete, -Approve; jurisdiction Garrett -> all counties" for the audit trail: what the change granted
    /// or removed, in catalog order and names.</summary>
    private async Task<string> DescribeChangeAsync(RoleDetail? before, RoleDetail after)
    {
        var counties = (await lookups.GetAsync()).Counties.ToDictionary(c => c.CountyId, c => c.CountyName);
        var permissions = await catalog.GetAsync();
        string Scope(RoleDetail r) => r.SeesAllCounties ? "all counties"
            : string.Join(", ", r.CountyIds.Select(id => counties.GetValueOrDefault(id, id.ToString())).Order());
        if (before is null)
            return string.Join(", ", permissions.Where(p => after.Permissions.Contains(p.PermissionCode)).Select(p => p.PermissionName)) + $"; {Scope(after)}";

        var changes = permissions
            .Where(p => before.Permissions.Contains(p.PermissionCode) != after.Permissions.Contains(p.PermissionCode))
            .Select(p => (after.Permissions.Contains(p.PermissionCode) ? "+" : "-") + p.PermissionName)
            .ToList();
        if (Scope(before) != Scope(after)) changes.Add($"jurisdiction {Scope(before)} -> {Scope(after)}");
        return changes.Count == 0 ? "no change to access" : string.Join(", ", changes);
    }

    private async Task LoadCountiesAsync()
    {
        ViewData["Counties"] = (await lookups.GetAsync()).Counties;
        ViewData["Catalog"] = await catalog.GetAsync();
    }
}
