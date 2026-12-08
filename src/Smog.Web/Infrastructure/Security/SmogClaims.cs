using System.Security.Claims;
using Smog.Web.Models;

namespace Smog.Web.Infrastructure.Security;

public static class SmogClaims
{
    public const string AppUserId = ClaimTypes.NameIdentifier;
    public const string UserName = ClaimTypes.Name;
    public const string Role = ClaimTypes.Role;
    public const string DisplayName = "smog:display_name";
    public const string JobTitle = "smog:job_title";
    public const string Permission = "smog:perm";
    public const string SessionId = "smog:sid";
    public const string County = "smog:county";
    public const string ValidatedUtc = "smog:validated";
}

/// <summary>
/// Permission codes from the catalog in auth.permission (table-driven since SMOG-RBAC-2). A role holds any set of them
/// (auth.rolePermission); the database enforces the same codes through auth.udfActorCan and row-level security.
/// </summary>
public static class Permissions
{
    // Record access and the names of the write actions within each record module.
    public const string Read = "read";
    public const string Update = "update";
    public const string Insert = "insert";
    public const string Delete = "delete";

    // Screens (modules). Adding a module: a row in auth.permission (6010_referenceData.sql) plus its controller.
    public const string Permits = "permits";
    public const string Licenses = "licenses";
    public const string Financials = "financials";
    public const string Compliance = "compliance";
    public const string PermitsInsert = Permits + "." + Insert;
    public const string PermitsUpdate = Permits + "." + Update;
    public const string PermitsDelete = Permits + "." + Delete;
    public const string LicensesInsert = Licenses + "." + Insert;
    public const string LicensesUpdate = Licenses + "." + Update;
    public const string LicensesDelete = Licenses + "." + Delete;
    public const string FinancialsInsert = Financials + "." + Insert;
    public const string FinancialsUpdate = Financials + "." + Update;
    public const string FinancialsDelete = Financials + "." + Delete;
    public const string ComplianceInsert = Compliance + "." + Insert;
    public const string ComplianceUpdate = Compliance + "." + Update;
    public const string ComplianceDelete = Compliance + "." + Delete;
    public const string Analytics = "analytics";
    public const string Dictionary = "dictionary";
    public const string ViewAudit = "viewAudit";
    public const string ManageUsers = "manageUsers";
    public const string ManageRoles = "manageRoles";

    // Special actions.
    public const string RevealPii = "revealPii";
    public const string Approve = "approve";

    /// <summary>Jurisdiction: not a catalog entry but the role's "all counties" flag (otherwise its county list).</summary>
    public const string AllCounties = "allCounties";

    public static string ForRecordAction(string module, string action) => $"{module}.{action}";

    public static string? RecordModule(string permission)
    {
        var separator = permission.IndexOf('.');
        return separator > 0 && permission[(separator + 1)..] is Insert or Update or Delete ? permission[..separator] : null;
    }
}

/// <summary>
/// Authorization policies. Every permission code is a policy named "perm:&lt;code&gt;", built on demand by
/// <see cref="PermissionPolicyProvider"/>, so a new catalog entry needs no registration.
/// </summary>
public static class Policies
{
    public const string Prefix = "perm:";
    public const string CanRead = Prefix + Permissions.Read;
    public const string PermitsInsert = Prefix + Permissions.PermitsInsert;
    public const string PermitsUpdate = Prefix + Permissions.PermitsUpdate;
    public const string LicensesInsert = Prefix + Permissions.LicensesInsert;
    public const string LicensesUpdate = Prefix + Permissions.LicensesUpdate;
    public const string FinancialsInsert = Prefix + Permissions.FinancialsInsert;
    public const string FinancialsUpdate = Prefix + Permissions.FinancialsUpdate;
    public const string ComplianceInsert = Prefix + Permissions.ComplianceInsert;
    public const string ComplianceUpdate = Prefix + Permissions.ComplianceUpdate;
    public const string CanRevealPii = Prefix + Permissions.RevealPii;
    public const string CanApprove = Prefix + Permissions.Approve;
    public const string CanViewAudit = Prefix + Permissions.ViewAudit;
    public const string CanManageUsers = Prefix + Permissions.ManageUsers;
    public const string CanManageRoles = Prefix + Permissions.ManageRoles;
    public const string Permits = Prefix + Permissions.Permits;
    public const string Licenses = Prefix + Permissions.Licenses;
    public const string Financials = Prefix + Permissions.Financials;
    public const string Compliance = Prefix + Permissions.Compliance;
    public const string Analytics = Prefix + Permissions.Analytics;
    public const string Dictionary = Prefix + Permissions.Dictionary;
}

/// <summary>Builds "perm:&lt;code&gt;" policies (signed in, holding that permission); defers everything else.</summary>
public sealed class PermissionPolicyProvider(Microsoft.Extensions.Options.IOptions<Microsoft.AspNetCore.Authorization.AuthorizationOptions> options)
    : Microsoft.AspNetCore.Authorization.DefaultAuthorizationPolicyProvider(options)
{
    public override async Task<Microsoft.AspNetCore.Authorization.AuthorizationPolicy?> GetPolicyAsync(string policyName)
    {
        if (!policyName.StartsWith(Policies.Prefix, StringComparison.Ordinal)) return await base.GetPolicyAsync(policyName);
        var permission = policyName[Policies.Prefix.Length..];
        var policy = new Microsoft.AspNetCore.Authorization.AuthorizationPolicyBuilder()
            .RequireAuthenticatedUser()
            .RequireClaim(SmogClaims.Permission, permission);
        if (Permissions.RecordModule(permission) is { } module)
            policy.RequireClaim(SmogClaims.Permission, Permissions.Read).RequireClaim(SmogClaims.Permission, module);
        return policy.Build();
    }
}

public interface ICurrentUser
{
    bool IsAuthenticated { get; }
    int? AppUserId { get; }
    string? UserName { get; }
    string? DisplayName { get; }
    string? SessionId { get; }
    bool Can(string permission);
}

public sealed class CurrentUser(IHttpContextAccessor accessor) : ICurrentUser
{
    private ClaimsPrincipal? Principal => accessor.HttpContext?.User;

    public bool IsAuthenticated => Principal?.Identity?.IsAuthenticated == true;

    public int? AppUserId =>
        IsAuthenticated && int.TryParse(Principal!.FindFirstValue(SmogClaims.AppUserId), out var id) ? id : null;

    public string? UserName => IsAuthenticated ? Principal!.FindFirstValue(SmogClaims.UserName) : null;

    public string? DisplayName => IsAuthenticated ? Principal!.FindFirstValue(SmogClaims.DisplayName) : null;

    public string? SessionId => IsAuthenticated ? Principal!.FindFirstValue(SmogClaims.SessionId) : null;

    public bool Can(string permission) => Principal?.HasPermission(permission) == true;
}

public static class ClaimsPrincipalExtensions
{
    public static IEnumerable<County> VisibleCounties(this ClaimsPrincipal principal, IEnumerable<County> counties) =>
        principal.HasPermission(Permissions.AllCounties) ? counties : counties.Where(c =>
            principal.HasClaim(SmogClaims.County, c.CountyId.ToString(System.Globalization.CultureInfo.InvariantCulture)));

    public static bool HasPermission(this ClaimsPrincipal principal, string permission) =>
        principal.Identity?.IsAuthenticated == true && principal.HasClaim(SmogClaims.Permission, permission)
        && (Permissions.RecordModule(permission) is not { } module
            || (principal.HasClaim(SmogClaims.Permission, Permissions.Read) && principal.HasClaim(SmogClaims.Permission, module)));

    public static string Initials(this ClaimsPrincipal principal)
    {
        var name = principal.FindFirstValue(SmogClaims.DisplayName) ?? principal.Identity?.Name ?? "?";
        var parts = name.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        return parts.Length switch
        {
            0 => "?",
            1 => parts[0][..1].ToUpperInvariant(),
            _ => string.Concat(parts[0][..1], parts[^1][..1]).ToUpperInvariant(),
        };
    }
}
