using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Smog.Web.Infrastructure.Data;

namespace Smog.Web.Controllers;

[Authorize]
[ResponseCache(Location = ResponseCacheLocation.None, NoStore = true)]
public sealed class NotificationsController(DatabaseNotificationService notifications) : Controller
{
    [HttpGet]
    public async Task<IActionResult> Index(int pageNumber = 1, CancellationToken cancellationToken = default) =>
        View(await notifications.GetInboxAsync(pageNumber, 25, cancellationToken));

    [HttpGet]
    public async Task<IActionResult> Preview(CancellationToken cancellationToken) =>
        PartialView("_DatabaseNotificationPreview", await notifications.GetInboxAsync(1, 3, cancellationToken));

    [HttpPost]
    public async Task<IActionResult> Read([FromForm] long throughId, CancellationToken cancellationToken)
    {
        if (throughId <= 0) return BadRequest();

        var inbox = await notifications.GetInboxAsync(1, 3, cancellationToken, throughId);
        return inbox is null ? StatusCode(StatusCodes.Status503ServiceUnavailable)
            : PartialView("_DatabaseNotificationPreview", inbox);
    }
}
