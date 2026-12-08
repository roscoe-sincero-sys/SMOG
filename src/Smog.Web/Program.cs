using System.Threading.RateLimiting;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.HttpOverrides;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.WebUtilities;
using Smog.Web.Data;
using Smog.Web.Infrastructure.Auditing;
using Smog.Web.Infrastructure.Data;
using Smog.Web.Infrastructure.Security;
using Smog.Web.Infrastructure.Web;

var builder = WebApplication.CreateBuilder(args);
var services = builder.Services;
var config = builder.Configuration;

builder.WebHost.ConfigureKestrel(o =>
{
    o.AddServerHeader = false;                // do not advertise the server software
    o.Limits.MaxRequestBodySize = 1_048_576;  // 1 MB: the application takes forms and no uploads
});

// ---- MVC, antiforgery (htmx sends the token in the RequestVerificationToken header) -------------------------------
services.AddControllersWithViews(options =>
{
    options.Filters.Add(new AutoValidateAntiforgeryTokenAttribute());
    options.Filters.Add<SmogExceptionFilter>();
});
services.AddAntiforgery(o =>
{
    o.HeaderName = "RequestVerificationToken";
    o.Cookie.Name = "smog.af";
    o.Cookie.SameSite = SameSiteMode.Strict;
    o.Cookie.SecurePolicy = CookieSecurePolicy.SameAsRequest;
});

// ---- Data protection: persist keys so cookies survive restarts and work across instances -------------------------
var keysPath = config["DataProtection:KeysPath"];
var dp = services.AddDataProtection().SetApplicationName("Smog");
if (!string.IsNullOrWhiteSpace(keysPath)) dp.PersistKeysToFileSystem(new DirectoryInfo(keysPath));

// ---- Authentication: cookie issued only after password + one-time code --------------------------------------------
services.AddAuthentication(CookieAuthenticationDefaults.AuthenticationScheme)
    .AddCookie(o =>
    {
        o.Cookie.Name = "smog.auth";
        o.Cookie.HttpOnly = true;
        o.Cookie.SameSite = SameSiteMode.Strict;
        o.Cookie.SecurePolicy = builder.Environment.IsDevelopment() ? CookieSecurePolicy.SameAsRequest : CookieSecurePolicy.Always;
        o.LoginPath = "/Account/Login";
        o.LogoutPath = "/Account/Logout";
        o.AccessDeniedPath = "/Account/AccessDenied";
        o.ExpireTimeSpan = TimeSpan.FromMinutes(config.GetValue("Security:SessionTimeoutMinutes", 30));
        // The revalidator handles sliding renewal so the warning and status requests can read the deadline without extending it.
        o.SlidingExpiration = false;
        o.Events.OnValidatePrincipal = ctx => ctx.HttpContext.RequestServices.GetRequiredService<PrincipalRevalidator>().ValidateAsync(ctx);
        o.Events.OnSignedIn = ctx =>
        {
            if (ctx.Properties.ExpiresUtc is { } expiresUtc) SessionTiming.SetExpiration(ctx.HttpContext, expiresUtc);
            return Task.CompletedTask;
        };
        o.Events.OnRedirectToLogin = async ctx =>
        {
            var expired = SessionTiming.AuditIdleTimeout(ctx.HttpContext, ctx.Options);
            if (expired) await ctx.HttpContext.SignOutAsync(ctx.Scheme.Name);
            var loginPath = (ctx.Request.PathBase + ctx.Options.LoginPath).Value!;
            var timerRequest = SessionTiming.IsTimerRequest(ctx.Request.Path);

            if (ctx.Request.Path.StartsWithSegments("/api") || timerRequest)
            {
                if (timerRequest)
                    ctx.Response.Headers.Location = expired ? QueryHelpers.AddQueryString(loginPath, "sessionExpired", "true") : loginPath;
                ctx.Response.StatusCode = StatusCodes.Status401Unauthorized;
                NoStatusPage(ctx.HttpContext);
                return;
            }

            // The browser opens the return URL with GET after sign-in, and Logout only accepts POST.
            var login = ctx.Request.Path.StartsWithSegments(ctx.Options.LogoutPath) ? loginPath : ctx.RedirectUri;
            if (expired) login = QueryHelpers.AddQueryString(login, "sessionExpired", "true");
            if (ctx.Request.IsHtmx()) { ctx.Response.Headers["HX-Redirect"] = login; ctx.Response.StatusCode = 200; }
            else ctx.Response.Redirect(login);
        };
        o.Events.OnRedirectToAccessDenied = async ctx =>
        {
            // Record the refusal on the request that was refused (its path, operation and record), not only on the
            // "Not permitted" page the browser is sent to afterwards. A refused delete names its record in the form.
            string? entityType = null, entityKey = null;
            if (ctx.Request.Path.StartsWithSegments("/Records") && ctx.Request.HasFormContentType)
            {
                var form = await ctx.Request.ReadFormAsync();
                entityType = Smog.Web.Data.RecordRepository.EntityModules.ContainsKey(form["entityType"].ToString()) ? form["entityType"].ToString() : null;
                entityKey = int.TryParse(form["id"], out var recordId) ? recordId.ToString(System.Globalization.CultureInfo.InvariantCulture) : null;
            }
            ctx.HttpContext.Audit(ActivityTypes.AccessDenied, entityType, entityKey, outcome: ActivityOutcomes.Denied,
                reasonCode: ReasonCodes.PolicyDenied, details: "Refused: the role lacks the permission this action requires");
            if (ctx.Request.Path.StartsWithSegments("/api") || ctx.Request.IsHtmx()) { ctx.Response.StatusCode = StatusCodes.Status403Forbidden; NoStatusPage(ctx.HttpContext); }
            else ctx.Response.Redirect(ctx.RedirectUri);
        };
    });

services.AddAuthorizationBuilder()
    .SetFallbackPolicy(new Microsoft.AspNetCore.Authorization.AuthorizationPolicyBuilder().RequireAuthenticatedUser().Build());
// "perm:<code>" policies for every permission in the catalog (auth.permission), built on demand.
services.AddSingleton<Microsoft.AspNetCore.Authorization.IAuthorizationPolicyProvider, PermissionPolicyProvider>();
services.AddMemoryCache();
services.AddSingleton<PermissionCatalog>();

// ---- Rate limiting -------------------------------------------------------------------------------------------------
// signin: per client IP, generous enough for an office behind one address; targeted attacks on one account are stopped
//         by the per-account lockout and code limit, which live in the database and so hold across instances.
// reads:  per signed-in user, on searches and the grid APIs, to slow bulk extraction. Held in memory per instance.
// Rejections are 429s, recorded in the audit trail as RATE_LIMITED (and alerted when repeated).
services.AddRateLimiter(o =>
{
    o.RejectionStatusCode = StatusCodes.Status429TooManyRequests;
    o.AddPolicy(RateLimits.SignIn, http => RateLimitPartition.GetFixedWindowLimiter(
        http.Connection.RemoteIpAddress?.ToString() ?? "unknown",
        _ => new FixedWindowRateLimiterOptions
        {
            PermitLimit = config.GetValue("Security:SignInRequestsPerMinute", 60), Window = TimeSpan.FromMinutes(1), QueueLimit = 0,
        }));
    o.AddPolicy(RateLimits.Reads, http => RateLimitPartition.GetSlidingWindowLimiter(
        http.User.FindFirst(SmogClaims.AppUserId)?.Value ?? "ip:" + http.Connection.RemoteIpAddress,
        _ => new SlidingWindowRateLimiterOptions
        {
            PermitLimit = config.GetValue("Security:ReadRequestsPerMinute", 120), Window = TimeSpan.FromMinutes(1), SegmentsPerWindow = 6,
            QueueLimit = 0,
        }));
});

services.AddHsts(o =>
{
    o.MaxAge = TimeSpan.FromDays(365);
    o.IncludeSubDomains = true;
});

var ingress = new TrustedIngress(config.GetSection("ForwardedHeaders"));
services.Insert(0, ServiceDescriptor.Singleton<IStartupFilter>(ingress));
services.PostConfigure<ForwardedHeadersOptions>(ingress.ConfigureForwarding);

// ---- Application services ----------------------------------------------------------------------------------------
services.AddHttpContextAccessor();
services.AddScoped<ICurrentUser, CurrentUser>();
services.AddScoped<ISqlConnectionFactory, SqlConnectionFactory>();
services.AddSingleton<IPasswordHasher, PasswordHasher>();
services.AddSingleton<IOtpCodeService, OtpCodeService>();
services.AddSingleton<IPiiProtector, PiiProtector>();
services.AddScoped<SignInService>();
services.AddScoped<PrincipalRevalidator>();
services.AddScoped<AuthRepository>();
services.AddScoped<LookupRepository>();
services.AddScoped<DashboardRepository>();
services.AddScoped<PermitRepository>();
services.AddScoped<LicenseRepository>();
services.AddScoped<WorkflowRepository>();
services.AddScoped<TermRepository>();
services.AddHostedService<PermitExpirationService>();
services.AddScoped<FinanceRepository>();
services.AddScoped<ComplianceRepository>();
services.AddScoped<ReportRepository>();
services.AddScoped<AuditRepository>();
services.AddScoped<RecordRepository>();
services.AddSingleton(provider => new DatabaseSignatureSettings(AppContext.BaseDirectory,
    provider.GetRequiredService<ILogger<DatabaseSignatureSettings>>()));
services.AddScoped<DatabaseNotificationService>();

// Audit trail (logs.userActivity): bounded queue, background writer with an encrypted disk spool, heartbeats and gap
// reporting. Correlation ids are issued by this server, never taken from an inbound traceparent header.
services.Configure<AuditOptions>(config.GetSection("Auditing"));
services.AddSingleton<System.Diagnostics.DistributedContextPropagator, ServerIssuedTraceIds>();
services.AddSingleton<AuditPseudonyms>();
services.AddSingleton<ActivityQueue>();
services.AddSingleton<ActivityWriterService>();
services.AddHostedService(sp => sp.GetRequiredService<ActivityWriterService>());

services.Configure<SmtpOptions>(config.GetSection("Smtp"));
if (builder.Environment.IsDevelopment() && config.GetValue("Security:DevelopmentOtpToLog", false))
    services.AddSingleton<IOtpDelivery, DevelopmentOtpDelivery>();
else
    services.AddSingleton<IOtpDelivery, SmtpOtpDelivery>();
services.AddSingleton<PasswordResetService>();
services.AddHostedService(sp => sp.GetRequiredService<PasswordResetService>());

// Security alerts: new high-severity unusual-activity findings are e-mailed to Security:Alerts:Recipients and logged.
services.Configure<SecurityAlertOptions>(config.GetSection("Security:Alerts"));
services.AddSingleton<ISecurityAlertNotifier, SecurityAlertNotifier>();
services.AddHostedService<SecurityAlertService>();

var app = builder.Build();

// ---- Startup guards ----------------------------------------------------------------------------------------------
// Fail at start, not on the first sign-in, when a required secret is missing or malformed.
_ = app.Services.GetRequiredService<IOtpCodeService>();
_ = app.Services.GetRequiredService<IPiiProtector>();
// The Development environment seeds demo accounts with published passwords and writes sign-in codes to the log, so it
// must never be reachable from another machine (a staging server started with ASPNETCORE_ENVIRONMENT=Development).
if (app.Environment.IsDevelopment())
{
    var urls = (config["urls"] ?? "").Split(';', StringSplitOptions.RemoveEmptyEntries);
    var exposed = urls.Where(u => !Uri.TryCreate(u.Replace("*", "wildcard").Replace("+", "wildcard"), UriKind.Absolute, out var uri) || !uri.IsLoopback).ToList();
    if (exposed.Count > 0)
        throw new InvalidOperationException($"The Development environment may only listen on localhost, not {string.Join(", ", exposed)}.");
}

// ---- Pipeline ----------------------------------------------------------------------------------------------------
app.UseForwardedHeaders();
if (!app.Environment.IsDevelopment())
{
    app.UseExceptionHandler("/Home/Error");
    app.UseHsts();
}
app.UseStatusCodePagesWithReExecute("/Home/Status/{0}");
app.UseHttpsRedirection();
app.UseMiddleware<SecurityHeadersMiddleware>();
app.UseStaticFiles();
app.UseRouting();
app.UseAuthentication();                        // before the rate limiter, so read limits are per user
app.UseMiddleware<ActivityLoggingMiddleware>(); // before the rate limiter, so rejected requests are audited
app.UseRateLimiter();
app.UseAuthorization();

app.MapControllerRoute(name: "default", pattern: "{controller=Home}/{action=Index}/{id?}");

app.Run();

// API and htmx callers get the bare status code, not an HTML status page.
static void NoStatusPage(HttpContext http)
{
    if (http.Features.Get<Microsoft.AspNetCore.Diagnostics.IStatusCodePagesFeature>() is { } f) f.Enabled = false;
}

public partial class Program;
