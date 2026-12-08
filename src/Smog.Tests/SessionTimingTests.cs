using System.Security.Claims;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.Http;
using Smog.Web.Infrastructure.Auditing;
using Smog.Web.Infrastructure.Security;

namespace Smog.Tests;

public class SessionTimingTests
{
    [Fact]
    public void AutomaticNotificationRequestsDoNotExtendTheSession()
    {
        Assert.True(SessionTiming.IsTimerRequest("/Notifications/Preview"));
        Assert.True(SessionTiming.IsTimerRequest("/Notifications/Read"));
        Assert.False(SessionTiming.IsTimerRequest("/Notifications"));
    }

    [Fact]
    public void ExpiredCookieRetainsTheAuditIdentity()
    {
        const string sessionToken = "635A420A55484FBA91097BEDEEC3B25B";
        var options = CreateOptions();
        var http = new DefaultHttpContext();
        http.Request.Headers.Cookie = "smog.auth=" + CreateCookie(options, DateTimeOffset.UtcNow.AddMinutes(-1), sessionToken);

        Assert.True(SessionTiming.AuditIdleTimeout(http, options));
        var activity = http.Activity();
        Assert.Equal(ActivityTypes.SessionEnded, activity.EventType);
        Assert.Equal(ReasonCodes.IdleTimeout, activity.ReasonCode);
        Assert.Equal("reviewer", activity.UserName);
        Assert.Equal(12, activity.AppUserId);
        Assert.Equal(ActivityHttpContextExtensions.SessionRef(sessionToken), activity.SessionId);
        Assert.False(http.User.Identity?.IsAuthenticated ?? false);
        Assert.False(SessionTiming.AuditIdleTimeout(http, options));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void OnlyAnExpiredProtectedCookieIsAudited(bool unprotectedCookie)
    {
        var options = CreateOptions();
        var http = new DefaultHttpContext();
        var cookie = unprotectedCookie ? "invalid" : CreateCookie(options, DateTimeOffset.UtcNow.AddMinutes(1), "test-session");
        http.Request.Headers.Cookie = "smog.auth=" + cookie;

        Assert.False(SessionTiming.AuditIdleTimeout(http, options));
        Assert.Null(http.Activity().AppUserId);
    }

    private static CookieAuthenticationOptions CreateOptions() => new()
    {
        Cookie = new CookieBuilder { Name = "smog.auth" },
        CookieManager = new ChunkingCookieManager(),
        TicketDataFormat = new TicketDataFormat(new EphemeralDataProtectionProvider().CreateProtector("SessionTimingTests"))
    };

    private static string CreateCookie(CookieAuthenticationOptions options, DateTimeOffset expiresUtc, string sessionToken)
    {
        var principal = new ClaimsPrincipal(new ClaimsIdentity([
            new Claim(SmogClaims.AppUserId, "12"),
            new Claim(SmogClaims.UserName, "reviewer"),
            new Claim(SmogClaims.SessionId, sessionToken)
        ], CookieAuthenticationDefaults.AuthenticationScheme));
        return options.TicketDataFormat.Protect(new AuthenticationTicket(principal,
            new AuthenticationProperties { ExpiresUtc = expiresUtc }, CookieAuthenticationDefaults.AuthenticationScheme));
    }
}
