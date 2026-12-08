using System.Globalization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.Filters;
using Microsoft.AspNetCore.Mvc.ModelBinding;
using Microsoft.AspNetCore.Mvc.ViewFeatures;
using Smog.Web.Infrastructure.Auditing;
using Smog.Web.Infrastructure.Data;

namespace Smog.Web.Infrastructure.Web;

public static class HtmxExtensions
{
    /// <summary>True for requests htmx makes (HX-Request header); those get partial views instead of full pages.</summary>
    public static bool IsHtmx(this HttpRequest request) => request.Headers.ContainsKey("HX-Request");
}

/// <summary>
/// Turns the stored procedures' deliberate errors into user-facing responses. For htmx requests the message is shown in
/// the page's live "flash" region (HX-Retarget) so screen readers announce it; for full-page requests the matching
/// status page is rendered. Access denials are classified in the audit trail.
/// </summary>
public sealed class SmogExceptionFilter(ITempDataDictionaryFactory tempDataFactory, IModelMetadataProvider metadata) : IExceptionFilter
{
    public void OnException(ExceptionContext context)
    {
        if (context.Exception is not SmogDataException ex) return;

        var http = context.HttpContext;
        var (status, heading) = ex switch
        {
            RecordNotFoundException => (StatusCodes.Status404NotFound, "Not found"),
            AccessDeniedException => (StatusCodes.Status403Forbidden, "Not permitted"),
            ConcurrencyConflictException => (StatusCodes.Status409Conflict, "Changed by someone else"),
            QuotaExceededException => (StatusCodes.Status429TooManyRequests, "Limit reached"),
            _ => (StatusCodes.Status422UnprocessableEntity, "Could not save"),
        };
        var message = ex is RecordNotFoundException ? "The record was not found, or you do not have access to it." : ex.Message;

        if (ex is AccessDeniedException)
            http.Audit(ActivityTypes.AccessDenied, details: message, outcome: ActivityOutcomes.Denied, reasonCode: ReasonCodes.RoleNotPermitted);
        else if (ex is QuotaExceededException)
            http.Audit(ActivityTypes.RateLimited, details: message, outcome: ActivityOutcomes.Denied, reasonCode: ReasonCodes.QuotaExceeded);
        else
        {
            var activity = http.Activity();
            activity.Outcome = ActivityOutcomes.Failure;
            activity.ReasonCode ??= ex switch
            {
                RecordNotFoundException => ReasonCodes.NotFound,
                ConcurrencyConflictException => ReasonCodes.Conflict,
                _ => ReasonCodes.BusinessRule,
            };
        }

        if (http.Request.Path.StartsWithSegments("/api"))
        {
            context.Result = new ObjectResult(new ProblemDetails { Status = status, Title = heading, Detail = message }) { StatusCode = status };
        }
        else if (http.Request.IsHtmx())
        {
            http.Response.Headers["HX-Retarget"] = "#flash";
            http.Response.Headers["HX-Reswap"] = "innerHTML";
            context.Result = new PartialViewResult
            {
                ViewName = "_Alert",
                ViewData = new ViewDataDictionary(metadata, context.ModelState) { Model = new AlertModel("error", heading, message) },
                TempData = tempDataFactory.GetTempData(http),
            };
        }
        else
        {
            context.Result = new ViewResult
            {
                ViewName = "StatusPage",
                StatusCode = status,
                ViewData = new ViewDataDictionary(metadata, context.ModelState) { Model = new AlertModel("error", heading, message) },
                TempData = tempDataFactory.GetTempData(http),
            };
        }
        context.ExceptionHandled = true;
    }
}

public sealed record AlertModel(string Type, string Heading, string Message);

/// <summary>Rate-limiter policy names (configured in Program.cs).</summary>
public static class RateLimits
{
    /// <summary>Sign-in, code verification, resend and password change: per client IP.</summary>
    public const string SignIn = "signin";

    /// <summary>Searches and grid APIs: per signed-in user.</summary>
    public const string Reads = "reads";
}

/// <summary>
/// Security headers for every response. script-src is 'self' only: no inline script anywhere in the app. Pages and API
/// responses are marked no-store, so permit, SSN and audit data is not kept by the browser cache, the back button after
/// sign-out, or a shared proxy. Versioned static assets stay cacheable.
/// </summary>
public sealed class SecurityHeadersMiddleware(RequestDelegate next, IConfiguration configuration)
{
    private static readonly string[] StaticPrefixes = ["/lib/", "/app/", "/css/", "/js/", "/img/", "/favicon"];
    private readonly string _tileHosts = configuration["Map:TileCspHosts"] ?? "https://*.tile.openstreetmap.org";

    public Task InvokeAsync(HttpContext context)
    {
        var h = context.Response.Headers;
        var path = context.Request.Path.Value ?? "/";
        if (!StaticPrefixes.Any(p => path.StartsWith(p, StringComparison.OrdinalIgnoreCase)))
        {
            h.CacheControl = "no-cache, no-store"; // the same value antiforgery sets, so it does not log an override
            h.Pragma = "no-cache";
        }
        h["X-Content-Type-Options"] = "nosniff";
        h["X-Frame-Options"] = "DENY";
        h["Referrer-Policy"] = "strict-origin-when-cross-origin";
        h["Permissions-Policy"] = "geolocation=(), camera=(), microphone=(), payment=()";
        h["Cross-Origin-Opener-Policy"] = "same-origin";
        h["Content-Security-Policy"] =
            "default-src 'self'; " +
            "script-src 'self'; " +
            // Angular component styles and Leaflet's positioning are injected at run time.
            "style-src 'self' 'unsafe-inline'; " +
            $"img-src 'self' data: {_tileHosts}; " +
            "font-src 'self'; connect-src 'self'; frame-ancestors 'none'; form-action 'self'; base-uri 'self'; object-src 'none'";
        return next(context);
    }
}

public static class Fmt
{
    private static readonly CultureInfo Us = CultureInfo.GetCultureInfo("en-US");
    private static readonly TimeZoneInfo Eastern = FindEastern();

    private static TimeZoneInfo FindEastern()
    {
        try { return TimeZoneInfo.FindSystemTimeZoneById("America/New_York"); }
        catch (TimeZoneNotFoundException) { return TimeZoneInfo.FindSystemTimeZoneById("Eastern Standard Time"); }
    }

    public static DateTime ToEastern(DateTime utc) =>
        TimeZoneInfo.ConvertTimeFromUtc(DateTime.SpecifyKind(utc, DateTimeKind.Utc), Eastern);

    public static DateTime EasternMidnightUtc(DateOnly date) =>
        TimeZoneInfo.ConvertTimeToUtc(date.ToDateTime(TimeOnly.MinValue), Eastern);

    public static string Money(decimal? value) => value is null ? "—" : value.Value.ToString("C2", Us);
    public static string Number(decimal? value, int decimals = 2) => value is null ? "—" : value.Value.ToString("N" + decimals, Us);
    public static string Date(DateTime? value) => value is null ? "—" : value.Value.ToString("MM/dd/yyyy", Us);
    public static string IsoDate(DateTime? value) => value?.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) ?? "";
    public static string UtcAsLocal(DateTime? utc) => utc is null ? "—" : ToEastern(utc.Value).ToString("MM/dd/yyyy h:mm tt", Us);

    /// <summary>Maryland fiscal year, named for the calendar year in which it ends (FY27 = July 2026 - June 2027).</summary>
    public static int FiscalYear(DateTime date) => date.Month >= 7 ? date.Year + 1 : date.Year;
}
