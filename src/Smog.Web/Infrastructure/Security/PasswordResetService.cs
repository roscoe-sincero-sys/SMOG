using System.Security.Cryptography;
using System.Text.Json;
using System.Threading.Channels;
using Microsoft.AspNetCore.DataProtection;
using Smog.Web.Data;
using Smog.Web.Infrastructure.Auditing;
using Smog.Web.Infrastructure.Data;
using Smog.Web.Infrastructure.Web;
using Smog.Web.Models;

namespace Smog.Web.Infrastructure.Security;

public sealed record PendingPasswordReset(Guid ChallengeToken, string UserName);

/// <summary>Queues reset-code delivery independently of the HTTP response and binds redemption to the requesting browser.</summary>
public sealed class PasswordResetService(
    IDataProtectionProvider protection,
    IServiceScopeFactory scopes,
    IOtpCodeService otp,
    IOtpDelivery delivery,
    IConfiguration configuration,
    ActivityQueue activity,
    ILogger<PasswordResetService> logger) : BackgroundService
{
    private const string PendingCookie = "smog.password-reset";
    public const int CodeLifetimeMinutes = 5;
    private static readonly TimeSpan CodeLifetime = TimeSpan.FromMinutes(CodeLifetimeMinutes);
    private static readonly TimeSpan BrowserLifetime = TimeSpan.FromMinutes(15);
    private readonly ITimeLimitedDataProtector _protector = protection.CreateProtector("Smog.PasswordReset").ToTimeLimitedDataProtector();
    private readonly Channel<ResetRequest> _requests = Channel.CreateBounded<ResetRequest>(256);

    public bool Request(HttpContext http, string userName)
    {
        var pending = new PendingPasswordReset(Guid.NewGuid(), userName);
        var cookieOptions = CookieOptions(http);
        cookieOptions.MaxAge = BrowserLifetime;
        http.Response.Cookies.Append(PendingCookie, _protector.Protect(JsonSerializer.Serialize(pending), BrowserLifetime), cookieOptions);

        // Queue the same work for every submitted name so neither account lookup nor mail delivery affects the response.
        return _requests.Writer.TryWrite(new ResetRequest(pending, DateTime.UtcNow, http.CorrelationId(),
            http.Connection.RemoteIpAddress?.ToString(), TrustedIngress.ProxyIpAddress(http)));
    }

    public PendingPasswordReset? GetPending(HttpContext http)
    {
        if (!http.Request.Cookies.TryGetValue(PendingCookie, out var value)) return null;
        try
        {
            return JsonSerializer.Deserialize<PendingPasswordReset>(_protector.Unprotect(value));
        }
        catch (Exception ex) when (ex is CryptographicException or FormatException or JsonException)
        {
            return null;
        }
    }

    public void ClearPending(HttpContext http) => http.Response.Cookies.Delete(PendingCookie, CookieOptions(http));

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        await foreach (var request in _requests.Reader.ReadAllAsync(stoppingToken))
            await DeliverCodeAsync(request, stoppingToken);
    }

    private async Task DeliverCodeAsync(ResetRequest request, CancellationToken stoppingToken)
    {
        if (DateTime.UtcNow - request.RequestedUtc >= BrowserLifetime - CodeLifetime) return;

        LoginUser? user = null;
        try
        {
            await using var scope = scopes.CreateAsyncScope();
            var auth = scope.ServiceProvider.GetRequiredService<AuthRepository>();
            user = await auth.GetUserForLoginAsync(request.Pending.UserName);
            if (user is not { IsActive: true, PasswordHash: not null }) return;

            var code = otp.GenerateCode();
            var token = request.Pending.ChallengeToken;
            await auth.CreateOtpChallengeAsync(token, user, otp.Hash(token, code), DateTime.UtcNow.Add(CodeLifetime),
                request.IpAddress, configuration.GetValue("Security:MaxPasswordResetCodesPerHour", 5), passwordReset: true);

            using var deliveryTimeout = CancellationTokenSource.CreateLinkedTokenSource(stoppingToken);
            deliveryTimeout.CancelAfter(TimeSpan.FromSeconds(30));
            await delivery.SendPasswordResetCodeAsync(user.Email, user.DisplayName, code, CodeLifetime, deliveryTimeout.Token);
            AuditDelivery(request, user, ActivityOutcomes.Success, details: "Password reset code sent");
        }
        catch (BusinessRuleException) when (user is not null)
        {
            AuditDelivery(request, user, ActivityOutcomes.Denied, ReasonCodes.CodeLimit, "Password reset code limit reached");
        }
        catch (AccessDeniedException) when (user is not null)
        {
            AuditDelivery(request, user, ActivityOutcomes.Denied, ReasonCodes.Conflict, "Reset account changed before code issuance");
        }
        catch (Exception ex) when (!stoppingToken.IsCancellationRequested)
        {
            logger.LogWarning(ex, "Could not process password reset request {CorrelationId}.", request.CorrelationId);
            AuditDelivery(request, user, ActivityOutcomes.Failure, "RESET_DELIVERY_FAILED", "Could not send a password reset code");
        }
    }

    private void AuditDelivery(ResetRequest request, LoginUser? user, string outcome, string? reasonCode = null, string? details = null) =>
        activity.Enqueue(new ActivityEvent
        {
            EventType = ActivityTypes.PasswordResetCodeSent, ActorType = ActorTypes.Service, Outcome = outcome, ReasonCode = reasonCode,
            AppUserId = user?.AppUserId, UserName = AuditText.Clean(user?.UserName, 100), EntityType = "USER",
            EntityKey = user?.AppUserId.ToString(System.Globalization.CultureInfo.InvariantCulture), Details = details,
            CorrelationId = request.CorrelationId, IpAddress = request.IpAddress, ProxyIpAddress = request.ProxyIpAddress
        });

    private static CookieOptions CookieOptions(HttpContext http) => new()
    {
        HttpOnly = true,
        Secure = http.Request.IsHttps,
        SameSite = SameSiteMode.Strict,
        Path = http.Request.PathBase.Add("/Account").Value,
        IsEssential = true
    };

    private sealed record ResetRequest(PendingPasswordReset Pending, DateTime RequestedUtc, string CorrelationId,
        string? IpAddress, string? ProxyIpAddress);
}
