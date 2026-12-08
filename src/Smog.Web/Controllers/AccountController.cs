using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using Smog.Web.Data;
using Smog.Web.Infrastructure.Auditing;
using Smog.Web.Infrastructure.Data;
using Smog.Web.Infrastructure.Security;
using Smog.Web.Models;

namespace Smog.Web.Controllers;

/// <summary>
/// Two-step sign-in: user name and password, then a six-character alphanumeric one-time code sent by e-mail.
/// Every step is recorded in logs.userActivity.
/// </summary>
public sealed class AccountController(
    AuthRepository auth,
    IPasswordHasher hasher,
    IOtpCodeService otp,
    IOtpDelivery delivery,
    SignInService signIn,
    PasswordResetService passwordReset,
    ActivityQueue activityQueue,
    ICurrentUser currentUser,
    IConfiguration configuration,
    AuditPseudonyms pseudonyms,
    ILogger<AccountController> logger) : Controller
{
    // One message for every failure (unknown name, wrong password, disabled or locked account), so the response never
    // tells an attacker whether an account exists or is locked. The audit log records the real reason.
    private const string GenericFailure =
        "The user name or password is incorrect, or the account is temporarily locked. Check both and try again. " +
        "After several failed attempts the account locks for a few minutes; an administrator can unlock it sooner.";

    private const string InvalidResetCode = "The reset code is invalid or has expired. Request a new code if you need one.";

    [AllowAnonymous, HttpGet]
    public IActionResult Login(string? returnUrl = null, bool sessionExpired = false)
    {
        if (User.Identity?.IsAuthenticated == true) return LocalRedirect(SafeReturnUrl(returnUrl));
        if (sessionExpired) TempData["SignInMessage"] = "Your session expired due to inactivity. Sign in again to continue.";
        return View(new LoginViewModel { ReturnUrl = returnUrl });
    }

    [AllowAnonymous, HttpPost, EnableRateLimiting(Infrastructure.Web.RateLimits.SignIn)]
    public async Task<IActionResult> Login(LoginViewModel model, CancellationToken ct)
    {
        if (!ModelState.IsValid) return View(model);

        var userName = model.UserName.Trim();
        var user = await auth.GetUserForLoginAsync(userName);

        if (user is null || !user.IsActive || user.PasswordHash is null)
        {
            hasher.VerifyDummy(model.Password); // same cost as a real check, so unknown names cannot be found by timing
            // A name that matches no account is stored only as a keyed hash: it is often a password typed in the wrong box.
            HttpContext.Audit(ActivityTypes.LoginPasswordFailed, "USER", user?.AppUserId,
                userName: user?.UserName ?? pseudonyms.UnknownUserName(userName), appUserId: user?.AppUserId, outcome: ActivityOutcomes.Failure,
                reasonCode: user is null ? ReasonCodes.UnknownUser : !user.IsActive ? ReasonCodes.AccountDisabled : ReasonCodes.NoPassword,
                details: user is null ? "Unknown user name" : !user.IsActive ? "Account disabled" : "No password set");
            return LoginFailed(model, GenericFailure);
        }

        var passwordOk = hasher.Verify(model.Password, user.PasswordHash); // always paid, so a locked account answers as slowly as any other

        if (user.LockoutEndUtc > DateTime.UtcNow)
        {
            HttpContext.Audit(ActivityTypes.LoginLockedOut, "USER", user.AppUserId, userName: user.UserName, appUserId: user.AppUserId,
                outcome: ActivityOutcomes.Denied, reasonCode: ReasonCodes.LockedOut,
                details: $"Sign-in attempted while locked out (password {(passwordOk ? "correct" : "wrong")})");
            return LoginFailed(model, GenericFailure);
        }

        if (!passwordOk)
        {
            var (count, lockoutEnd) = await auth.RecordLoginFailureAsync(user.AppUserId,
                configuration.GetValue("Security:MaxFailedPasswordAttempts", 5), configuration.GetValue("Security:LockoutMinutes", 15));
            if (lockoutEnd > DateTime.UtcNow)
            {
                HttpContext.Audit(ActivityTypes.LoginLockedOut, "USER", user.AppUserId, userName: user.UserName, appUserId: user.AppUserId,
                    outcome: ActivityOutcomes.Denied, reasonCode: ReasonCodes.LockedNow, details: $"Locked after {count} failed password attempts");
                return LoginFailed(model, GenericFailure);
            }
            HttpContext.Audit(ActivityTypes.LoginPasswordFailed, "USER", user.AppUserId, userName: user.UserName, appUserId: user.AppUserId,
                outcome: ActivityOutcomes.Failure, reasonCode: ReasonCodes.WrongPassword, details: $"Wrong password ({count} consecutive)");
            return LoginFailed(model, GenericFailure);
        }

        var issueError = await IssueCodeAsync(user, ct);
        if (issueError is not null) return LoginFailed(model, issueError);
        HttpContext.Audit(ActivityTypes.LoginPasswordOk, "USER", user.AppUserId, userName: user.UserName, appUserId: user.AppUserId,
            details: "Password accepted; one-time code issued");
        return RedirectToAction(nameof(Verify), new { returnUrl = model.ReturnUrl });
    }

    [AllowAnonymous, HttpGet]
    public IActionResult Verify(string? returnUrl = null)
    {
        var pending = signIn.GetPending(HttpContext);
        if (pending is null) return RedirectToAction(nameof(Login), new { returnUrl });
        return View(new VerifyViewModel { ReturnUrl = returnUrl, MaskedEmail = pending.MaskedEmail, CodeLength = otp.CodeLength,
            LifetimeMinutes = (int)otp.Lifetime.TotalMinutes });
    }

    [AllowAnonymous, HttpPost, EnableRateLimiting(Infrastructure.Web.RateLimits.SignIn)]
    public async Task<IActionResult> Verify(VerifyViewModel model)
    {
        var pending = signIn.GetPending(HttpContext);
        if (pending is null) return RedirectToAction(nameof(Login), new { returnUrl = model.ReturnUrl });
        model.MaskedEmail = pending.MaskedEmail;
        model.CodeLength = otp.CodeLength;
        model.LifetimeMinutes = (int)otp.Lifetime.TotalMinutes;

        var code = otp.Normalize(model.Code);
        if (code.Length != otp.CodeLength)
        {
            ModelState.AddModelError(nameof(model.Code), $"Enter the {otp.CodeLength}-character code from the e-mail.");
            return View(model);
        }

        var result = await auth.VerifyOtpChallengeAsync(pending.ChallengeToken, otp.Hash(pending.ChallengeToken, code), otp.MaxAttempts);
        switch (result.ResultCode)
        {
            case "VERIFIED" when await signIn.SignInAsync(HttpContext, pending.AppUserId, verifiedChallengeToken: pending.ChallengeToken):
                signIn.ClearPending(HttpContext);
                HttpContext.Audit(ActivityTypes.OtpVerified, "USER", pending.AppUserId, userName: pending.UserName, appUserId: pending.AppUserId,
                    details: "Sign-in completed");
                return LocalRedirect(SafeReturnUrl(model.ReturnUrl));

            case "INVALID":
                HttpContext.Audit(ActivityTypes.OtpFailed, "USER", pending.AppUserId, userName: pending.UserName, appUserId: pending.AppUserId,
                    outcome: ActivityOutcomes.Failure, reasonCode: ReasonCodes.WrongCode, details: $"Wrong code; {result.RemainingAttempts} attempt(s) left");
                ModelState.AddModelError(nameof(model.Code),
                    $"That code is not correct. {result.RemainingAttempts} attempt{(result.RemainingAttempts == 1 ? "" : "s")} left.");
                return View(model);

            default: // LOCKED, EXPIRED, NOT_FOUND, or the account was disabled in the meantime
                signIn.ClearPending(HttpContext);
                HttpContext.Audit(ActivityTypes.OtpFailed, "USER", pending.AppUserId, userName: pending.UserName, appUserId: pending.AppUserId,
                    outcome: ActivityOutcomes.Failure, reasonCode: "CODE_" + result.ResultCode, details: $"Code rejected: {result.ResultCode}");
                TempData["SignInMessage"] = result.ResultCode switch
                {
                    "LOCKED" => "Too many incorrect codes. Sign in again to get a new code.",
                    "EXPIRED" => "That code has expired. Sign in again to get a new code.",
                    _ => "That sign-in attempt is no longer valid. Sign in again.",
                };
                return RedirectToAction(nameof(Login), new { returnUrl = model.ReturnUrl });
        }
    }

    [AllowAnonymous, HttpPost, EnableRateLimiting(Infrastructure.Web.RateLimits.SignIn)]
    public async Task<IActionResult> Resend(string? returnUrl, CancellationToken ct)
    {
        var pending = signIn.GetPending(HttpContext);
        if (pending is null) return RedirectToAction(nameof(Login), new { returnUrl });

        // Require the password again if the original step is old, so the pending cookie cannot be replayed indefinitely.
        if (DateTime.UtcNow - pending.IssuedUtc > TimeSpan.FromMinutes(15))
        {
            signIn.ClearPending(HttpContext);
            return RedirectToAction(nameof(Login), new { returnUrl });
        }

        var user = await auth.GetUserForLoginAsync(pending.UserName);
        if (user is not { IsActive: true, PasswordHash: not null } || user.PasswordChangedUtc > pending.IssuedUtc)
        {
            signIn.ClearPending(HttpContext);
            return RedirectToAction(nameof(Login), new { returnUrl });
        }

        var issueError = await IssueCodeAsync(user, ct, pending.IssuedUtc);
        if (issueError is not null)
        {
            if (issueError == TooManyCodes)
            {
                TempData["VerifyMessage"] = issueError;
                return RedirectToAction(nameof(Verify), new { returnUrl });
            }
            return RedirectToAction(nameof(Login), new { returnUrl });
        }
        HttpContext.Audit(ActivityTypes.OtpSent, "USER", user.AppUserId, userName: user.UserName, appUserId: user.AppUserId, details: "New code requested");
        TempData["VerifyMessage"] = "A new code has been sent. Earlier codes no longer work.";
        return RedirectToAction(nameof(Verify), new { returnUrl });
    }

    [AllowAnonymous, HttpGet]
    public IActionResult ForgotPassword() => User.Identity?.IsAuthenticated == true
        ? RedirectToAction(nameof(ChangePassword))
        : View(new ForgotPasswordViewModel());

    [AllowAnonymous, HttpPost, EnableRateLimiting(Infrastructure.Web.RateLimits.SignIn)]
    public IActionResult ForgotPassword(ForgotPasswordViewModel model)
    {
        if (User.Identity?.IsAuthenticated == true) return RedirectToAction(nameof(ChangePassword));
        if (!ModelState.IsValid) return View(model);

        var userName = model.UserName.Trim();
        var queued = passwordReset.Request(HttpContext, userName);
        HttpContext.Audit(ActivityTypes.PasswordResetRequested, "USER", userName: pseudonyms.UnknownUserName(userName),
            outcome: queued ? ActivityOutcomes.Success : ActivityOutcomes.Failure,
            reasonCode: queued ? null : "RESET_QUEUE_FULL", details: "Password reset requested");
        return RedirectToAction(nameof(ResetPassword));
    }

    [AllowAnonymous, HttpGet]
    public IActionResult ResetPassword()
    {
        if (User.Identity?.IsAuthenticated == true) return RedirectToAction(nameof(ChangePassword));
        return passwordReset.GetPending(HttpContext) is null
            ? RedirectToAction(nameof(ForgotPassword))
            : View(new ResetPasswordViewModel());
    }

    [AllowAnonymous, HttpPost, EnableRateLimiting(Infrastructure.Web.RateLimits.SignIn)]
    public async Task<IActionResult> ResetPassword(ResetPasswordViewModel model)
    {
        if (User.Identity?.IsAuthenticated == true) return RedirectToAction(nameof(ChangePassword));
        var pending = passwordReset.GetPending(HttpContext);
        if (pending is null) return RedirectToAction(nameof(ForgotPassword));
        if (!ModelState.IsValid) return View(model);

        var code = otp.Normalize(model.Code);
        if (code.Length != otp.CodeLength)
            ModelState.AddModelError(nameof(model.Code), $"Enter the {otp.CodeLength}-character code from the email.");
        var policyError = PasswordPolicy.Validate(model.NewPassword, pending.UserName);
        if (policyError is not null) ModelState.AddModelError(nameof(model.NewPassword), policyError);
        if (!ModelState.IsValid) return View(model);

        var result = await auth.CompletePasswordResetAsync(pending.ChallengeToken, otp.Hash(pending.ChallengeToken, code),
            hasher.Hash(model.NewPassword), otp.MaxAttempts);
        if (result.ResultCode != "RESET")
        {
            HttpContext.Audit(ActivityTypes.PasswordReset, "USER", result.AppUserId, appUserId: result.AppUserId,
                userName: result.UserName ?? pseudonyms.UnknownUserName(pending.UserName), outcome: ActivityOutcomes.Denied,
                reasonCode: "RESET_" + result.ResultCode, details: "Password reset code rejected");
            ModelState.AddModelError(nameof(model.Code), InvalidResetCode);
            return View(model);
        }

        passwordReset.ClearPending(HttpContext);
        signIn.ClearPending(HttpContext);
        HttpContext.Audit(ActivityTypes.PasswordReset, "USER", result.AppUserId, appUserId: result.AppUserId,
            userName: result.UserName, details: "Password reset completed and existing sessions ended");
        try
        {
            using var noticeTimeout = new CancellationTokenSource(TimeSpan.FromSeconds(30));
            await delivery.SendPasswordResetNoticeAsync(result.Email!, result.DisplayName!, noticeTimeout.Token);
        }
        catch (Exception ex)
        {
            logger.LogWarning(ex, "Could not send the password reset notification to user {AppUserId}.", result.AppUserId);
        }

        TempData["SignInMessage"] = "Your password was reset. Sign in with your new password.";
        return RedirectToAction(nameof(Login));
    }

    [HttpPost]
    public async Task<IActionResult> Logout()
    {
        HttpContext.Audit(ActivityTypes.Logout, "USER", currentUser.AppUserId, details: "Signed out; session ended");
        await signIn.SignOutAsync(HttpContext, currentUser.SessionId);
        TempData["SignInMessage"] = "You have signed out.";
        return RedirectToAction(nameof(Login));
    }

    [HttpGet]
    public IActionResult SessionStatus() => NoContent();

    [HttpPost]
    public IActionResult SessionWarning()
    {
        if (SessionTiming.RemainingMilliseconds(HttpContext) is not { } remaining
            || remaining > SessionTiming.WarningMilliseconds(configuration))
            return Ok();

        HttpContext.Audit(ActivityTypes.SessionWarning, "USER", currentUser.AppUserId, details: "Session timeout warning issued");
        return NoContent();
    }

    [HttpPost]
    public async Task<IActionResult> KeepAlive()
    {
        await HttpContext.SignInAsync(CookieAuthenticationDefaults.AuthenticationScheme, User,
            new AuthenticationProperties { IsPersistent = false, AllowRefresh = true });
        HttpContext.Audit(ActivityTypes.SessionExtended, "USER", currentUser.AppUserId,
            details: "User chose to stay signed in");
        return NoContent();
    }

    [HttpGet]
    public IActionResult ChangePassword() => View(new ChangePasswordViewModel());

    [HttpPost, EnableRateLimiting(Infrastructure.Web.RateLimits.SignIn)]
    public async Task<IActionResult> ChangePassword(ChangePasswordViewModel model)
    {
        var policyError = PasswordPolicy.Validate(model.NewPassword, currentUser.UserName);
        if (policyError is not null) ModelState.AddModelError(nameof(model.NewPassword), policyError);
        if (model.NewPassword != model.ConfirmPassword) ModelState.AddModelError(nameof(model.ConfirmPassword), "The passwords do not match.");
        if (!ModelState.IsValid) return View(model);

        var user = await auth.GetUserForLoginAsync(currentUser.UserName!);
        if (user is null || !hasher.Verify(model.CurrentPassword, user.PasswordHash))
        {
            HttpContext.Audit(ActivityTypes.PasswordChange, "USER", currentUser.AppUserId, outcome: ActivityOutcomes.Failure,
                reasonCode: ReasonCodes.CurrentPasswordWrong, details: "Password change refused: current password incorrect");
            ModelState.AddModelError(nameof(model.CurrentPassword), "The current password is incorrect.");
            return View(model);
        }

        // The new password ends every other session of this user; this one is then rotated to a new session id.
        await auth.SetPasswordAsync(user.AppUserId, hasher.Hash(model.NewPassword), keepSessionToken: currentUser.SessionId);
        await signIn.SignInAsync(HttpContext, user.AppUserId, replacesSessionToken: currentUser.SessionId);
        HttpContext.Audit(ActivityTypes.PasswordChange, "USER", user.AppUserId, details: "Changed own password; other sessions ended, this session rotated");
        TempData["Flash"] = "Your password has been changed. You have been signed out everywhere else.";
        return RedirectToAction("Index", "Home");
    }

    [AllowAnonymous, HttpGet]
    public IActionResult AccessDenied()
    {
        // The refusal itself is recorded on the refused request (OnRedirectToAccessDenied); this is only the page that explains it.
        HttpContext.Audit(ActivityTypes.PageView, details: "Shown the not-permitted page");
        Response.StatusCode = StatusCodes.Status403Forbidden;
        return View("StatusPage", new Infrastructure.Web.AlertModel("error", "Not permitted",
            "Your role does not include access to that page. Contact an administrator if you need it."));
    }

    private const string TooManyCodes =
        "Too many sign-in codes have been requested for this account. Wait an hour and try again, or contact an administrator.";

    /// <summary>Opens a challenge and e-mails the code. Returns a message if issuance was refused.</summary>
    private async Task<string?> IssueCodeAsync(LoginUser user, CancellationToken ct, DateTime? originalIssuedUtc = null)
    {
        var issuedUtc = originalIssuedUtc ?? DateTime.UtcNow;
        var code = otp.GenerateCode();
        var token = new Guid(System.Security.Cryptography.RandomNumberGenerator.GetBytes(16));
        try
        {
            await auth.CreateOtpChallengeAsync(token, user, otp.Hash(token, code), DateTime.UtcNow.Add(otp.Lifetime),
                HttpContext.Connection.RemoteIpAddress?.ToString(), configuration.GetValue("Security:MaxOtpCodesPerHour", 10));
        }
        catch (BusinessRuleException)
        {
            HttpContext.Audit(ActivityTypes.OtpFailed, "USER", user.AppUserId, userName: user.UserName, appUserId: user.AppUserId,
                outcome: ActivityOutcomes.Denied, reasonCode: ReasonCodes.CodeLimit, details: "Code refused: hourly limit of sign-in codes reached");
            return TooManyCodes;
        }
        catch (AccessDeniedException)
        {
            signIn.ClearPending(HttpContext);
            HttpContext.Audit(ActivityTypes.OtpFailed, "USER", user.AppUserId, userName: user.UserName, appUserId: user.AppUserId,
                outcome: ActivityOutcomes.Denied, reasonCode: ReasonCodes.Conflict, details: "Sign-in account changed before code issuance");
            return GenericFailure;
        }

        try
        {
            await delivery.SendAsync(user.Email, user.DisplayName, code, otp.Lifetime, ct);
        }
        catch (Exception ex)
        {
            logger.LogError(ex, "Could not deliver the one-time code to user {AppUserId}.", user.AppUserId);
            throw;
        }

        signIn.SetPending(HttpContext, new PendingSignIn(token, user.AppUserId, user.UserName, SignInService.MaskEmail(user.Email),
            issuedUtc));
        HttpContext.AuditAdditional(activityQueue, ActivityTypes.OtpSent, $"Code sent to {SignInService.MaskEmail(user.Email)}",
            user.UserName, user.AppUserId);
        return null;
    }

    private IActionResult LoginFailed(LoginViewModel model, string message)
    {
        ModelState.AddModelError(string.Empty, message);
        model.Password = string.Empty;
        return View(nameof(Login), model);
    }

    private string SafeReturnUrl(string? returnUrl)
    {
        if (string.IsNullOrEmpty(returnUrl) || !Url.IsLocalUrl(returnUrl)) return "/";

        // Links from a sign-in flow already in progress can still carry a POST-only account action.
        var path = PathString.FromUriComponent(Url.Content(returnUrl)!.Split('?', '#')[0]);
        if (path.StartsWithSegments(Request.PathBase, out var relativePath)) path = relativePath;
        return path.StartsWithSegments("/Account/Logout") || SessionTiming.IsTimerRequest(path) ? "/" : returnUrl;
    }
}
