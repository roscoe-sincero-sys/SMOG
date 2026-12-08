using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Authorization.Infrastructure;
using Microsoft.Extensions.Options;
using Smog.Web.Infrastructure.Security;
using Smog.Web.Models;

namespace Smog.Tests;

/// <summary>The application side of the table-driven roles. The database rules are tested against SQL Server (SECURITY-REVIEW.md).</summary>
public class RbacTests
{
    [Fact]
    public void BuildPrincipal_GrantsExactlyTheRolesPermissionCodes()
    {
        var staff = new UserPrincipal
        {
            AppUserId = 3, UserName = "reviewer", DisplayName = "R", RoleCode = "REVIEWER", RoleName = "Staff", IsActive = true,
            Permissions = [Permissions.Read, Permissions.Permits, Permissions.Compliance, Permissions.PermitsUpdate],
            CountyIds = [1, 11],
        };
        var p = SignInService.BuildPrincipal(staff, "ABC");
        Assert.True(p.HasPermission(Permissions.Read));
        Assert.True(p.HasPermission(Permissions.Permits));
        Assert.True(p.HasPermission(Permissions.Compliance));
        Assert.True(p.HasPermission(Permissions.PermitsUpdate));
        Assert.False(p.HasPermission(Permissions.ComplianceUpdate));
        Assert.False(p.HasPermission(Permissions.Analytics));
        Assert.False(p.HasPermission(Permissions.RevealPii));
        Assert.False(p.HasPermission(Permissions.AllCounties));
        Assert.Equal(["1", "11"], p.FindAll(SmogClaims.County).Select(c => c.Value));
    }

    [Fact]
    public void AllCountiesRole_GetsTheJurisdictionClaim()
    {
        var auditor = new UserPrincipal { AppUserId = 4, UserName = "auditor", DisplayName = "A", RoleCode = "AUDITOR", IsActive = true,
            SeesAllCounties = true, Permissions = ["read", "viewAudit"] };
        Assert.True(SignInService.BuildPrincipal(auditor, "S").HasPermission(Permissions.AllCounties));
    }

    [Theory]
    [InlineData(Permissions.Permits, false)]
    [InlineData(Permissions.Licenses, false)]
    [InlineData(Permissions.Financials, true)]
    [InlineData(Permissions.Compliance, true)]
    public void MixedRole_GrantsWritesOnlyInSelectedModules(string module, bool canWrite)
    {
        var principal = SignInService.BuildPrincipal(new UserPrincipal
        {
            AppUserId = 5, UserName = "mixed", IsActive = true,
            Permissions = [Permissions.Read, Permissions.Permits, Permissions.Licenses, Permissions.Financials, Permissions.Compliance,
                Permissions.FinancialsInsert, Permissions.FinancialsUpdate, Permissions.FinancialsDelete,
                Permissions.ComplianceInsert, Permissions.ComplianceUpdate, Permissions.ComplianceDelete],
        }, "S");
        Assert.True(principal.HasPermission(Permissions.Read));
        Assert.True(principal.HasPermission(module));
        foreach (var action in new[] { Permissions.Insert, Permissions.Update, Permissions.Delete })
            Assert.Equal(canWrite, principal.HasPermission(Permissions.ForRecordAction(module, action)));
    }

    [Theory]
    [InlineData(Permissions.Financials, Permissions.FinancialsUpdate)]
    [InlineData(Permissions.Read, Permissions.FinancialsUpdate)]
    [InlineData(Permissions.Read, Permissions.Financials, Permissions.Update)]
    public void ModuleWrite_RequiresReadScreenAndExactWriteGrant(params string[] codes)
    {
        var user = new UserPrincipal { AppUserId = 5, UserName = "mixed", IsActive = true, Permissions = codes };
        Assert.False(SignInService.BuildPrincipal(user, "S").HasPermission(Permissions.FinancialsUpdate));
    }

    [Theory]
    [InlineData("perm:analytics", "analytics")]
    [InlineData("perm:someFutureModule", "someFutureModule")]   // a new catalog entry needs no code to become a policy
    public async Task PolicyProvider_BuildsAPolicyForAnyPermissionCode(string policyName, string code)
    {
        var provider = new PermissionPolicyProvider(Options.Create(new AuthorizationOptions()));
        var policy = await provider.GetPolicyAsync(policyName);
        var claim = Assert.Single(policy!.Requirements.OfType<ClaimsAuthorizationRequirement>());
        Assert.Equal(SmogClaims.Permission, claim.ClaimType);
        Assert.Equal([code], claim.AllowedValues);
    }

    [Fact]
    public async Task PolicyProvider_RequiresRecordReadAndModuleAccessForWrites()
    {
        var provider = new PermissionPolicyProvider(Options.Create(new AuthorizationOptions()));
        var policy = await provider.GetPolicyAsync(Policies.FinancialsUpdate);
        var claims = policy!.Requirements.OfType<ClaimsAuthorizationRequirement>().ToList();
        Assert.All(claims, claim => Assert.Equal(SmogClaims.Permission, claim.ClaimType));
        Assert.Equal(new[] { Permissions.FinancialsUpdate, Permissions.Read, Permissions.Financials }.Order(),
            claims.Select(claim => Assert.Single(claim.AllowedValues!)).Order());
    }

    [Fact]
    public async Task PolicyProvider_LeavesOtherPoliciesAlone() =>
        Assert.Null(await new PermissionPolicyProvider(Options.Create(new AuthorizationOptions())).GetPolicyAsync("SomethingElse"));
}
