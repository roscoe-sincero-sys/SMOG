using System.Net;
using System.Net.Mail;

namespace Smog.Web.Infrastructure.Security;

/// <summary>Delivers one-time codes and password reset notifications.</summary>
public interface IOtpDelivery
{
    Task SendAsync(string email, string displayName, string code, TimeSpan lifetime, CancellationToken cancellationToken);
    Task SendPasswordResetCodeAsync(string email, string displayName, string code, TimeSpan lifetime, CancellationToken cancellationToken);
    Task SendPasswordResetNoticeAsync(string email, string displayName, CancellationToken cancellationToken);
}

public sealed class SmtpOptions
{
    public string Host { get; set; } = "";
    public int Port { get; set; } = 587;
    public bool EnableSsl { get; set; } = true;
    public string? UserName { get; set; }
    public string? Password { get; set; }
    public string From { get; set; } = "";
    public string FromName { get; set; } = "SMOG Licensure & Permit System";
}

/// <summary>Production delivery by e-mail through the configured SMTP relay (section "Smtp").</summary>
public sealed class SmtpOtpDelivery(Microsoft.Extensions.Options.IOptions<SmtpOptions> options) : IOtpDelivery
{
    public Task SendAsync(string email, string displayName, string code, TimeSpan lifetime, CancellationToken cancellationToken) =>
        SendMessageAsync(email, displayName, "Your SMOG sign-in code", $"""
            Hello {displayName},

            Your SMOG sign-in code is: {code}

            The code expires in {(int)lifetime.TotalMinutes} minutes and can be used once.
            If you did not try to sign in, contact your administrator: someone may know your password.
            """, cancellationToken);

    public Task SendPasswordResetCodeAsync(string email, string displayName, string code, TimeSpan lifetime, CancellationToken cancellationToken) =>
        SendMessageAsync(email, displayName, "Your SMOG password reset code", $"""
            Hello {displayName},

            Your SMOG password reset code is: {code}

            Enter this code in the browser where you requested it. It expires in {(int)lifetime.TotalMinutes} minutes and can be used once.
            If you did not request a password reset, you can ignore this message.
            """, cancellationToken);

    public Task SendPasswordResetNoticeAsync(string email, string displayName, CancellationToken cancellationToken) =>
        SendMessageAsync(email, displayName, "Your SMOG password was reset", $"""
            Hello {displayName},

            Your SMOG password was reset and your existing sessions were signed out.
            If you did not make this change, contact your SMOG administrator.
            """, cancellationToken);

    private async Task SendMessageAsync(string email, string displayName, string subject, string body, CancellationToken cancellationToken)
    {
        var o = options.Value;
        using var message = new MailMessage
        {
            From = new MailAddress(o.From, o.FromName),
            Subject = subject,
            Body = body,
        };
        message.To.Add(new MailAddress(email, displayName));

        using var client = new SmtpClient(o.Host, o.Port) { EnableSsl = o.EnableSsl };
        if (!string.IsNullOrEmpty(o.UserName))
            client.Credentials = new NetworkCredential(o.UserName, o.Password);
        await client.SendMailAsync(message, cancellationToken);
    }
}

/// <summary>
/// DEVELOPMENT ONLY: writes the code to the application log instead of sending e-mail, so a developer can sign in
/// without an SMTP relay. Registered only when the environment is Development (see Program.cs).
/// </summary>
public sealed class DevelopmentOtpDelivery(ILogger<DevelopmentOtpDelivery> logger) : IOtpDelivery
{
    public Task SendAsync(string email, string displayName, string code, TimeSpan lifetime, CancellationToken cancellationToken)
    {
        logger.LogWarning("DEVELOPMENT one-time code for {Email}: {Code} (expires in {Minutes} min)", email, code, (int)lifetime.TotalMinutes);
        return Task.CompletedTask;
    }

    public Task SendPasswordResetCodeAsync(string email, string displayName, string code, TimeSpan lifetime, CancellationToken cancellationToken)
    {
        logger.LogWarning("DEVELOPMENT password reset code for {Email}: {Code} (expires in {Minutes} min)", email, code, (int)lifetime.TotalMinutes);
        return Task.CompletedTask;
    }

    public Task SendPasswordResetNoticeAsync(string email, string displayName, CancellationToken cancellationToken)
    {
        logger.LogInformation("DEVELOPMENT password reset notification for {Email}.", email);
        return Task.CompletedTask;
    }
}
