using System.Globalization;
using System.Security.Claims;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.Http.Features;
using Smog.Web.Infrastructure.Auditing;

namespace Smog.Web.Infrastructure.Security;

public static class SessionTiming
{
    private const string RemainingHeader = "X-Smog-Session-Remaining-Ms";
    private static readonly object ExpirationKey = new();

    public static bool IsTimerRequest(PathString path) => path.StartsWithSegments("/Account/SessionWarning")
        || path.StartsWithSegments("/Account/SessionStatus") || path.StartsWithSegments("/Account/KeepAlive")
        || path.StartsWithSegments("/Notifications/Preview") || path.StartsWithSegments("/Notifications/Read");

    public static long WarningMilliseconds(IConfiguration configuration) =>
        Math.Clamp(configuration.GetValue("Security:SessionTimeoutMinutes", 30) * 30_000L, 0, 120_000);

    public static void SetExpiration(HttpContext http, DateTimeOffset expiration)
    {
        if (!http.Items.ContainsKey(ExpirationKey))
            http.Response.OnStarting(() =>
            {
                http.Response.Headers[RemainingHeader] = RemainingMilliseconds(http)?.ToString(CultureInfo.InvariantCulture);
                return Task.CompletedTask;
            });

        // AuthenticationProperties serializes the cookie deadline to whole UTC seconds.
        http.Items[ExpirationKey] = DateTimeOffset.FromUnixTimeSeconds(expiration.ToUnixTimeSeconds());
    }

    public static long? RemainingMilliseconds(HttpContext http) => http.Items[ExpirationKey] is DateTimeOffset expiration
        ? Math.Max(0, (long)(expiration - DateTimeOffset.UtcNow).TotalMilliseconds) : null;

    internal static bool AuditIdleTimeout(HttpContext http, CookieAuthenticationOptions options)
    {
        // The handler has already rejected the cookie. Read the protected ticket only to attribute the expiry in the audit log.
        if (http.Activity().Classified) return false;
        var cookie = options.CookieManager.GetRequestCookie(http, options.Cookie.Name!);
        if (string.IsNullOrEmpty(cookie)) return false;

        var binding = http.Features.Get<ITlsTokenBindingFeature>()?.GetProvidedTokenBindingId();
        var ticket = options.TicketDataFormat.Unprotect(cookie, binding is null ? null : Convert.ToBase64String(binding));
        var now = (options.TimeProvider ?? TimeProvider.System).GetUtcNow();
        if (ticket?.Properties.ExpiresUtc is not { } expiration || expiration >= now) return false;

        var sessionToken = ticket.Principal.FindFirstValue(SmogClaims.SessionId);
        if (string.IsNullOrEmpty(sessionToken) || !int.TryParse(ticket.Principal.FindFirstValue(SmogClaims.AppUserId), out var userId))
            return false;

        http.Audit(ActivityTypes.SessionEnded, "USER", userId, appUserId: userId,
            userName: ticket.Principal.FindFirstValue(SmogClaims.UserName), outcome: ActivityOutcomes.Denied,
            reasonCode: ReasonCodes.IdleTimeout, details: "Signed out after the session expired due to inactivity");
        http.Activity().SessionId = ActivityHttpContextExtensions.SessionRef(sessionToken);
        return true;
    }
}
