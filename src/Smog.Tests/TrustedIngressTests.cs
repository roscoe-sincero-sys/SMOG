using System.Net;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.HttpOverrides;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Smog.Web.Infrastructure.Auditing;
using Smog.Web.Infrastructure.Web;

namespace Smog.Tests;

public class TrustedIngressTests
{
    [Theory]
    [InlineData("173.245.48.20", "203.0.113.10", "173.245.48.20")]
    [InlineData("::ffff:173.245.48.20", "203.0.113.10", "173.245.48.20")]
    [InlineData("2606:4700::20", "2001:db8::10", "2606:4700::20")]
    public async Task CloudflareResolvesTheVisitorAndRecordsThePeer(string peer, string visitor, string expectedProxy)
    {
        var activity = await RecordAsync(peer, [visitor], "198.51.100.10");

        Assert.Equal(visitor, activity.IpAddress);
        Assert.Equal(expectedProxy, activity.ProxyIpAddress);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("invalid")]
    [InlineData("203.0.113.10, 203.0.113.11")]
    public async Task InvalidCloudflareHeaderDoesNotFallBackToAnotherClientHeader(string? visitor)
    {
        const string peer = "173.245.48.20";
        var activity = await RecordAsync(peer, visitor is null ? [] : [visitor], "198.51.100.10");

        Assert.Equal(peer, activity.IpAddress);
        Assert.Equal(peer, activity.ProxyIpAddress);
    }

    [Fact]
    public async Task DuplicateCloudflareHeadersLeaveThePeerAsTheEffectiveAddress()
    {
        const string peer = "173.245.48.20";
        var activity = await RecordAsync(peer, ["203.0.113.10", "203.0.113.11"], "198.51.100.10");

        Assert.Equal(peer, activity.IpAddress);
        Assert.Equal(peer, activity.ProxyIpAddress);
    }

    [Theory]
    [InlineData("203.0.113.20", true)]
    [InlineData("173.245.48.20", false)]
    public async Task DirectConnectionsRecordTheirOwnAddress(string peer, bool cloudflareEnabled)
    {
        var activity = await RecordAsync(peer, ["203.0.113.10"], "198.51.100.10", cloudflareEnabled);

        Assert.Equal(peer, activity.IpAddress);
        Assert.Null(activity.ProxyIpAddress);
    }

    [Theory]
    [InlineData("10.0.0.2")]
    [InlineData("127.0.0.1")]
    public async Task TrustedReverseProxiesUseStandardForwarding(string peer)
    {
        var activity = await RecordAsync(peer, ["203.0.113.10"], "198.51.100.10, 198.51.100.11");

        Assert.Equal("198.51.100.11", activity.IpAddress);
        Assert.Equal(peer, activity.ProxyIpAddress);
    }

    private static async Task<ActivityEvent> RecordAsync(string peer, string[] cloudflareHeader, string forwardedFor,
        bool cloudflareEnabled = true)
    {
        var configuration = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["ForwardedHeaders:KnownProxies:0"] = "10.0.0.2",
            ["ForwardedHeaders:Cloudflare:Enabled"] = cloudflareEnabled.ToString(),
            ["ForwardedHeaders:Cloudflare:Networks:0"] = "173.245.48.0/20",
            ["ForwardedHeaders:Cloudflare:Networks:1"] = "2606:4700::/32"
        }).Build();
        var ingress = new TrustedIngress(configuration.GetSection("ForwardedHeaders"));
        var options = new ForwardedHeadersOptions();
        ingress.ConfigureForwarding(options);

        using var services = new ServiceCollection().AddLogging().BuildServiceProvider();
        var activity = new ActivityEvent();
        var app = new ApplicationBuilder(services);
        ingress.Configure(builder =>
        {
            builder.UseForwardedHeaders(options);
            builder.Run(http =>
            {
                ActivityLoggingMiddleware.FillRequestFields(http, activity);
                return Task.CompletedTask;
            });
        })(app);

        var context = new DefaultHttpContext { RequestServices = services };
        context.Connection.RemoteIpAddress = IPAddress.Parse(peer);
        context.Request.Headers[ForwardedHeadersDefaults.XForwardedForHeaderName] = forwardedFor;
        if (cloudflareHeader.Length > 0)
            context.Request.Headers["CF-Connecting-IP"] = cloudflareHeader;
        await app.Build()(context);
        return activity;
    }
}
