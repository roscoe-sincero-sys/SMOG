using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using Smog.Web.Data;
using Smog.Web.Infrastructure.Auditing;
using Smog.Web.Infrastructure.Security;
using Smog.Web.Infrastructure.Web;
using Smog.Web.Models;

namespace Smog.Web.Controllers;

public sealed class HomeController(DashboardRepository dashboard, PermissionCatalog catalog) : Controller
{
    [HttpGet]
    public async Task<IActionResult> Index()
    {
        // A role without the read permission (e.g. user administration only) has no dashboard: send it to the first
        // screen it can open, in menu order.
        if (!User.HasPermission(Permissions.Read))
        {
            var first = (await catalog.ScreensForAsync(User)).FirstOrDefault();
            return first?.ScreenUrl is { } url ? LocalRedirect(url) : RedirectToAction("AccessDenied", "Account");
        }
        var (summary, permits, licenses) = await dashboard.GetAsync();
        var alerts = await dashboard.GetAlertsAsync();
        return View(new DashboardViewModel { Summary = summary, PermitQueue = permits, LicenseQueue = licenses, Alerts = alerts });
    }

    /// <summary>Header search: suggestions for htmx as the user types, or a results page on submit.</summary>
    [HttpGet, EnableRateLimiting(RateLimits.Reads), Authorize(Policy = Policies.CanRead)]
    public async Task<IActionResult> Search(string? q, string? type)
    {
        q = q?.Trim();
        var suggestions = Request.IsHtmx();
        var types = SearchHit.Types.Where(t => User.HasPermission(ScreenOf(t.Key))).ToArray();
        var hits = string.IsNullOrEmpty(q) || q.Length < 2 || (type is not null && !types.Any(t => t.Key == type))
            ? [] : await dashboard.GlobalSearchAsync(q, type, suggestions ? 5 : 25);
        // Only results the user can open: each record type belongs to a screen.
        hits = hits.Where(h => User.HasPermission(ScreenOf(h.EntityType))).ToList();
        HttpContext.Audit(ActivityTypes.Search, "GLOBAL", details: $"q=\"{Truncate(q, 100)}\"; {hits.Count} result(s)", resultCount: hits.Count);
        ViewData["Query"] = q;
        ViewData["Type"] = type;
        ViewData["Types"] = types;
        return suggestions ? PartialView("_SearchSuggestions", hits) : View(hits);
    }

    private static string ScreenOf(string entityType) => entityType switch
    {
        "PERMIT" => Permissions.Permits,
        "LICENSE" => Permissions.Licenses,
        "BOND" or "RECEIPT" => Permissions.Financials,
        "VIOLATION" => Permissions.Compliance,
        _ => Permissions.Read,
    };

    // Re-executed by UseStatusCodePagesWithReExecute with the original method, so it accepts any verb and skips antiforgery.
    // The code is read from route data, not bound as a parameter: the re-executed request still carries the original body,
    // and when that body cannot be read (too large, malformed) model binding fails for every parameter, route values included.
    [AllowAnonymous, IgnoreAntiforgeryToken, Route("/Home/Status/{code:int}")]
    public IActionResult Status()
    {
        var code = int.TryParse(RouteData.Values["code"]?.ToString(), out var c) && c is >= 400 and <= 599 ? c : 500;
        var model = code switch
        {
            404 => new AlertModel("warning", "Page not found", "The page or record was not found, or you do not have access to it."),
            403 => new AlertModel("error", "Not permitted", "You do not have permission to view this page."),
            413 => new AlertModel("error", "Request too large", "The request was larger than this application accepts."),
            429 => new AlertModel("warning", "Too many attempts", "Too many requests in a short time. Wait a minute and try again."),
            _ => new AlertModel("error", "Something went wrong", $"The request could not be completed (status {code})."),
        };
        Response.StatusCode = code;
        return View("StatusPage", model);
    }

    [AllowAnonymous, IgnoreAntiforgeryToken, Route("/Home/Error")]
    public IActionResult Error()
    {
        Response.StatusCode = 500;
        return View("StatusPage", new AlertModel("error", "Something went wrong",
            "An unexpected error occurred. It has been logged. Try again, and contact support if it keeps happening."));
    }

    private static string? Truncate(string? s, int max) => s is null || s.Length <= max ? s : s[..max];
}
