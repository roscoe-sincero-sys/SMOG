using System.Globalization;
using System.Security.Claims;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.DataProtection;
using Smog.Web.Data;
using Smog.Web.Infrastructure.Auditing;
using Smog.Web.Infrastructure.Data;
using Smog.Web.Models;

namespace Smog.Web.Infrastructure.Security;

/// <summary>State carried between the password step and the one-time-code step, in a data-protected cookie.</summary>
public sealed record PendingSignIn(Guid ChallengeToken, int AppUserId, string UserName, string MaskedEmail, DateTime IssuedUtc);

public sealed class SignInService(IDataProtectionProvider dataProtection, AuthRepository auth)
{
    public const string PendingCookie = "smog.pending";
    private static readonly TimeSpan PendingLifetime = TimeSpan.FromMinutes(15);
    private readonly ITimeLimitedDataProtector _protector =
        dataProtection.CreateProtector("Smog.PendingSignIn").ToTimeLimitedDataProtector();

    public void SetPending(HttpContext http, PendingSignIn pending)
    {
        var payload = string.Join('|', pending.ChallengeToken.ToString("N"), pending.AppUserId, pending.UserName,
            pending.MaskedEmail, pending.IssuedUtc.ToString("O", CultureInfo.InvariantCulture));
        http.Response.Cookies.Append(PendingCookie, _protector.Protect(payload, PendingLifetime), new CookieOptions
        {
            HttpOnly = true,
            Secure = http.Request.IsHttps,
            SameSite = SameSiteMode.Strict,
            Path = "/Account",
            MaxAge = PendingLifetime,
            IsEssential = true,
        });
    }

    public PendingSignIn? GetPending(HttpContext http)
    {
        if (!http.Request.Cookies.TryGetValue(PendingCookie, out var value) || string.IsNullOrEmpty(value)) return null;
        try
        {
            var parts = _protector.Unprotect(value).Split('|');
            return new PendingSignIn(Guid.ParseExact(parts[0], "N"), int.Parse(parts[1], CultureInfo.InvariantCulture), parts[2], parts[3],
                DateTime.Parse(parts[4], CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind));
        }
        catch (Exception) // tampered, expired or from an old key ring
        {
            return null;
        }
    }

    public void ClearPending(HttpContext http) => http.Response.Cookies.Delete(PendingCookie, new CookieOptions { Path = "/Account" });

    public static ClaimsPrincipal BuildPrincipal(UserPrincipal u, string sessionId)
    {
        var claims = new List<Claim>
        {
            new(SmogClaims.AppUserId, u.AppUserId.ToString(CultureInfo.InvariantCulture)),
            new(SmogClaims.UserName, u.UserName),
            new(SmogClaims.DisplayName, u.DisplayName),
            new(SmogClaims.JobTitle, u.JobTitle ?? u.RoleName),
            new(SmogClaims.Role, u.RoleCode),
            new(SmogClaims.SessionId, sessionId),
            new(SmogClaims.ValidatedUtc, DateTime.UtcNow.ToString("O", CultureInfo.InvariantCulture)),
        };
        // One claim per permission code the role holds (auth.rolePermission), plus the jurisdiction flag.
        claims.AddRange(u.Permissions.Distinct().Select(p => new Claim(SmogClaims.Permission, p)));
        if (u.SeesAllCounties) claims.Add(new Claim(SmogClaims.Permission, Permissions.AllCounties));
        claims.AddRange(u.CountyIds.Select(id => new Claim(SmogClaims.County, id.ToString(CultureInfo.InvariantCulture))));
        return new ClaimsPrincipal(new ClaimsIdentity(claims, CookieAuthenticationDefaults.AuthenticationScheme, SmogClaims.UserName, SmogClaims.Role));
    }

    /// <summary>
    /// Issues the authentication cookie for a new server-side session (auth.userSession). Every sign-in gets a fresh
    /// random session id, so a session id seen before sign-in can never be carried into it. With
    /// <paramref name="replacesSessionToken"/>, the old session is ended and replaced (rotation after a password change).
    /// </summary>
    public async Task<bool> SignInAsync(HttpContext http, int appUserId, string? replacesSessionToken = null, Guid? verifiedChallengeToken = null)
    {
        var principal = await auth.GetPrincipalAsync(appUserId);
        if (principal is null || !principal.IsActive) return false;
        var sessionId = Convert.ToHexString(System.Security.Cryptography.RandomNumberGenerator.GetBytes(16));
        try
        {
            await auth.StartSessionAsync(sessionId, appUserId, replacesSessionToken, verifiedChallengeToken, http.Connection.RemoteIpAddress?.ToString(),
                Auditing.ActivityHttpContextExtensions.Truncate(http.Request.Headers.UserAgent.ToString(), 400));
        }
        catch (AccessDeniedException) when (replacesSessionToken is null)
        {
            return false;
        }
        await http.SignInAsync(CookieAuthenticationDefaults.AuthenticationScheme, BuildPrincipal(principal, sessionId),
            new AuthenticationProperties { IsPersistent = false, AllowRefresh = true });
        return true;
    }

    /// <summary>Ends the server-side session and removes the cookie, so a copy of the cookie stops working too.</summary>
    public async Task SignOutAsync(HttpContext http, string? sessionId)
    {
        if (!string.IsNullOrEmpty(sessionId)) await auth.EndSessionAsync(sessionId);
        await http.SignOutAsync(CookieAuthenticationDefaults.AuthenticationScheme);
    }

    public static string MaskEmail(string email)
    {
        var at = email.IndexOf('@');
        if (at <= 1) return "your e-mail address";
        return $"{email[0]}{new string('*', Math.Min(at - 1, 6))}{email[at..]}";
    }
}

/// <summary>
/// Runs on every authenticated request. Checks the cookie's server-side session (auth.userSession): a session that was
/// signed out, ended by a password or privilege change, past its absolute lifetime, or whose user was disabled is
/// rejected at once, even if someone still holds a copy of the cookie. Every few minutes it also re-reads the user so
/// display details and permissions in the cookie stay current.
/// </summary>
public sealed class PrincipalRevalidator(AuthRepository auth, IConfiguration configuration, ILogger<PrincipalRevalidator> logger)
{
    private static readonly TimeSpan RefreshInterval = TimeSpan.FromMinutes(5);

    public async Task ValidateAsync(CookieValidatePrincipalContext context)
    {
        var principal = context.Principal;
        if (principal is null) return;

        var sessionId = principal.FindFirstValue(SmogClaims.SessionId);
        if (string.IsNullOrEmpty(sessionId) || !int.TryParse(principal.FindFirstValue(SmogClaims.AppUserId), out var id))
        {
            await RejectAsync(context, null, "cookie without a session", "SESSION_MISSING");
            return;
        }

        var state = await auth.GetSessionStateAsync(sessionId, configuration.GetValue("Security:AbsoluteSessionLifetimeMinutes", 720));
        if (state is null || !state.IsActive || state.AppUserId != id)
        {
            await RejectAsync(context, id, state is null ? "unknown session" : $"session {state.SessionState.ToLowerInvariant()}"
                + (state.EndReasonCode is null ? "" : $" ({state.EndReasonCode})"),
                state is null ? "SESSION_UNKNOWN" : "SESSION_" + (state.EndReasonCode ?? state.SessionState).ToUpperInvariant());
            return;
        }

        var validated = principal.FindFirstValue(SmogClaims.ValidatedUtc);
        var refreshPrincipal = !DateTime.TryParse(validated, CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out var at)
            || DateTime.UtcNow - at >= RefreshInterval
            || principal.FindAll(SmogClaims.Permission).Any(c => c.Value is Permissions.Insert or Permissions.Update or Permissions.Delete);
        if (refreshPrincipal)
        {
            var user = await auth.GetPrincipalAsync(id);
            if (user is null || !user.IsActive)
            {
                await RejectAsync(context, id, "account no longer active", ReasonCodes.AccountDisabled);
                return;
            }
            context.ReplacePrincipal(SignInService.BuildPrincipal(user, sessionId));
        }

        if (context.Properties.ExpiresUtc is not { } expiration) return;

        var now = (context.Options.TimeProvider ?? TimeProvider.System).GetUtcNow();
        if (!SessionTiming.IsTimerRequest(context.Request.Path) && context.Properties.AllowRefresh != false
            && context.Properties.IssuedUtc is { } issued && (refreshPrincipal || expiration - now < now - issued))
        {
            context.ShouldRenew = true;
            expiration = now + (expiration - issued);
        }
        SessionTiming.SetExpiration(context.HttpContext, expiration);
    }

    private async Task RejectAsync(CookieValidatePrincipalContext context, int? appUserId, string reason, string reasonCode)
    {
        logger.LogInformation("Rejecting authentication cookie for user {AppUserId}: {Reason}.", appUserId, reason);
        context.HttpContext.Audit(ActivityTypes.SessionEnded, "USER", appUserId, appUserId: appUserId,
            userName: context.Principal?.FindFirstValue(SmogClaims.UserName), outcome: ActivityOutcomes.Denied,
            reasonCode: reasonCode, details: $"Session refused: {reason}");
        context.HttpContext.Activity().SessionId ??= ActivityHttpContextExtensions.SessionRef(context.Principal?.FindFirstValue(SmogClaims.SessionId));
        context.RejectPrincipal();
        await context.HttpContext.SignOutAsync(CookieAuthenticationDefaults.AuthenticationScheme);
    }
}
