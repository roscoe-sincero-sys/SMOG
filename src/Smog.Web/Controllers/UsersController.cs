using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Smog.Web.Data;
using Smog.Web.Infrastructure.Auditing;
using Smog.Web.Infrastructure.Data;
using Smog.Web.Infrastructure.Security;
using Smog.Web.Models;

namespace Smog.Web.Controllers;

/// <summary>User administration: accounts, the role each user holds (which carries their jurisdiction), passwords and unlocks.</summary>
[Authorize(Policy = Policies.CanManageUsers)]
public sealed class UsersController(AuthRepository auth, IPasswordHasher hasher, ICurrentUser currentUser, PermissionCatalog catalog) : Controller
{
    [HttpGet]
    public async Task<IActionResult> Index(string? q, string? role, string? status)
    {
        q = q?.Trim();
        var users = await auth.GetUsersAsync();
        ViewData["Roles"] = users.DistinctBy(u => u.RoleCode).OrderBy(u => u.RoleName).ToList();
        ViewData["Query"] = q;
        ViewData["Role"] = role;
        ViewData["Status"] = status;
        return View(users.Where(u => (string.IsNullOrEmpty(q) || u.DisplayName.Contains(q, StringComparison.OrdinalIgnoreCase)
                || u.UserName.Contains(q, StringComparison.OrdinalIgnoreCase) || u.Email.Contains(q, StringComparison.OrdinalIgnoreCase))
            && (role is null || string.Equals(u.RoleCode, role, StringComparison.OrdinalIgnoreCase))
            && (status is null || string.Equals(u.AccountStatus, status, StringComparison.OrdinalIgnoreCase))).ToList());
    }

    [HttpGet]
    public async Task<IActionResult> Edit(int? id)
    {
        await LoadFormDataAsync();
        if (id is null) return View(new UserEditModel());
        var u = await auth.GetUserAsync(id.Value);
        if (u is null) throw new RecordNotFoundException("User not found.");
        return View(new UserEditModel
        {
            AppUserId = u.AppUserId, UserName = u.UserName, DisplayName = u.DisplayName, Email = u.Email, JobTitle = u.JobTitle,
            RoleCode = u.RoleCode, IsActive = u.IsActive,
        });
    }

    [HttpPost]
    public async Task<IActionResult> Edit(UserEditModel model)
    {
        if (model.AppUserId is null)
        {
            var error = PasswordPolicy.Validate(model.NewPassword, model.UserName);
            if (error is not null) ModelState.AddModelError(nameof(model.NewPassword), error);
        }
        if (!ModelState.IsValid)
        {
            await LoadFormDataAsync();
            return View(model);
        }

        try
        {
            // A change of role or active flag ends that user's sessions in the same transaction, so the change applies at
            // once; the administrator's own session is kept when they edit themselves. Without "manage roles", the
            // procedure refuses a role broader than the administrator's own.
            var previous = model.AppUserId is null ? null : await auth.GetUserAsync(model.AppUserId.Value);
            var (id, sessionsEnded) = await auth.SaveUserAsync(new UserSave
            {
                AppUserId = model.AppUserId, UserName = model.UserName.Trim(), DisplayName = model.DisplayName.Trim(), Email = model.Email.Trim(),
                JobTitle = model.JobTitle?.Trim(), RoleCode = model.RoleCode, IsActive = model.IsActive,
            }, keepSessionToken: currentUser.SessionId);
            if (model.AppUserId is null) await auth.SetPasswordAsync(id, hasher.Hash(model.NewPassword!));
            var roleChange = previous is null ? $"role {model.RoleCode}"
                : previous.RoleCode == model.RoleCode ? $"role {model.RoleCode} (unchanged)" : $"role {previous.RoleCode} -> {model.RoleCode}";
            HttpContext.Audit(ActivityTypes.UserAdmin, "USER", id,
                details: $"{(model.AppUserId is null ? "Created" : "Updated")} user {model.UserName}: {roleChange}, active {model.IsActive}; " +
                         $"{sessionsEnded} session(s) ended");
            TempData["Flash"] = sessionsEnded > 0
                ? $"User {model.UserName} saved. Their access changed, so they have been signed out ({sessionsEnded} session(s))."
                : $"User {model.UserName} saved.";
            return RedirectToAction(nameof(Index));
        }
        catch (BusinessRuleException ex)
        {
            HttpContext.Audit(ActivityTypes.UserAdmin, "USER", model.AppUserId, outcome: ActivityOutcomes.Failure,
                reasonCode: ReasonCodes.BusinessRule, details: $"User {model.UserName} not saved: {ex.Message}");
            ModelState.AddModelError(string.Empty, ex.Message);
            await LoadFormDataAsync();
            return View(model);
        }
    }

    /// <summary>Containment: signs the user out everywhere at once. They can sign in again unless the account is disabled.</summary>
    [HttpPost]
    public async Task<IActionResult> EndSessions(int id)
    {
        var u = await auth.GetUserAsync(id);
        if (u is null) throw new RecordNotFoundException("User not found.");
        var ended = await auth.EndUserSessionsAsync(id, keepSessionToken: id == currentUser.AppUserId ? currentUser.SessionId : null);
        HttpContext.Audit(ActivityTypes.UserAdmin, "USER", id, details: $"Signed {u.UserName} out everywhere; {ended} session(s) ended");
        TempData["Flash"] = $"{u.DisplayName} has been signed out everywhere ({ended} session(s)). To stop them signing in again, make the account inactive.";
        return RedirectToAction(nameof(Edit), new { id });
    }

    [HttpGet]
    public async Task<IActionResult> SetPassword(int id)
    {
        var u = await auth.GetUserAsync(id);
        if (u is null) throw new RecordNotFoundException("User not found.");
        return View(new SetPasswordModel { AppUserId = id, DisplayName = u.DisplayName, UserName = u.UserName });
    }

    /// <summary>Sets a new password and clears any lockout (the procedure resets the failure count).</summary>
    [HttpPost]
    public async Task<IActionResult> SetPassword(SetPasswordModel model)
    {
        // Names come from the database, not the posted form, so the policy check and the audit entry describe the real account.
        var u = await auth.GetUserAsync(model.AppUserId);
        if (u is null) throw new RecordNotFoundException("User not found.");
        model.UserName = u.UserName;
        model.DisplayName = u.DisplayName;

        var error = PasswordPolicy.Validate(model.NewPassword, model.UserName);
        if (error is not null) ModelState.AddModelError(nameof(model.NewPassword), error);
        if (!ModelState.IsValid) return View(model);

        // Every session of the user ends, except the administrator's own when resetting their own password.
        var self = model.AppUserId == currentUser.AppUserId;
        await auth.SetPasswordAsync(model.AppUserId, hasher.Hash(model.NewPassword), keepSessionToken: self ? currentUser.SessionId : null);
        HttpContext.Audit(ActivityTypes.UserAdmin, "USER", model.AppUserId,
            details: $"Password reset and lockout cleared for {model.UserName}; their other sessions ended");
        TempData["Flash"] = $"Password set for {model.DisplayName}. Any lockout has been cleared and they have been signed out everywhere.";
        return RedirectToAction(nameof(Index));
    }

    private async Task LoadFormDataAsync()
    {
        ViewData["Roles"] = await auth.GetRolesAsync();
        ViewData["Catalog"] = await catalog.GetAsync();
    }
}
