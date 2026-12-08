using System.Net;
using Microsoft.AspNetCore.HttpOverrides;
using ProxyNetwork = Microsoft.AspNetCore.HttpOverrides.IPNetwork;

namespace Smog.Web.Infrastructure.Web;

internal sealed class TrustedIngress : IStartupFilter
{
    private readonly IPAddress[] _knownProxies;
    private readonly ProxyNetwork[] _cloudflareNetworks;

    public TrustedIngress(IConfigurationSection forwarding)
    {
        _knownProxies = (forwarding.GetSection("KnownProxies").Get<string[]>() ?? [])
            .Select(address => Normalize(IPAddress.Parse(address))).ToArray();

        var cloudflare = forwarding.GetSection("Cloudflare");
        var cloudflareEnabled = cloudflare.GetValue<bool>("Enabled");
        _cloudflareNetworks = cloudflareEnabled
            ? (cloudflare.GetSection("Networks").Get<string[]>() ?? []).Select(cidr => ProxyNetwork.Parse(cidr)).ToArray()
            : [];
        if (cloudflareEnabled && (_cloudflareNetworks.Length == 0 || _cloudflareNetworks.Any(network => network.PrefixLength == 0)))
            throw new InvalidOperationException("ForwardedHeaders:Cloudflare:Networks must specify trusted Cloudflare ranges when enabled.");
    }

    public void ConfigureForwarding(ForwardedHeadersOptions options)
    {
        options.ForwardedHeaders = ForwardedHeaders.XForwardedFor | ForwardedHeaders.XForwardedProto;
        options.ForwardLimit = 1;

        // Set the trust list explicitly. The hosting defaults may clear it when automatic forwarding is enabled.
        options.KnownProxies.Clear();
        options.KnownNetworks.Clear();
        options.KnownProxies.Add(IPAddress.IPv6Loopback);
        options.KnownNetworks.Add(ProxyNetwork.Parse("127.0.0.0/8"));
        foreach (var proxy in _knownProxies) options.KnownProxies.Add(proxy);
        foreach (var network in _cloudflareNetworks) options.KnownNetworks.Add(network);
    }

    // Capture the peer before any forwarded headers middleware, including the one IIS can add automatically.
    public Action<IApplicationBuilder> Configure(Action<IApplicationBuilder> next) => app =>
    {
        app.Use(CapturePeerAsync);
        next(app);
    };

    private Task CapturePeerAsync(HttpContext http, RequestDelegate next)
    {
        if (http.Connection.RemoteIpAddress is { } remote)
        {
            var address = Normalize(remote);
            var cloudflare = _cloudflareNetworks.Any(network => network.Contains(address));
            http.Features.Set(new IngressPeer(address, cloudflare || _knownProxies.Contains(address)));
            if (cloudflare)
            {
                var client = http.Request.Headers["CF-Connecting-IP"];
                // Use Cloudflare's single client address. A missing or malformed value leaves the peer as the effective IP.
                if (client.Count == 1 && IPAddress.TryParse(client[0], out var ip))
                    http.Request.Headers[ForwardedHeadersDefaults.XForwardedForHeaderName] = Normalize(ip).ToString();
                else
                    http.Request.Headers.Remove(ForwardedHeadersDefaults.XForwardedForHeaderName);
            }
        }

        return next(http);
    }

    internal static string? ProxyIpAddress(HttpContext http) => http.Features.Get<IngressPeer>() is { } peer
        && (peer.IsKnownProxy || (http.Connection.RemoteIpAddress is { } client && !peer.Address.Equals(Normalize(client))))
            ? peer.Address.ToString() : null;

    private static IPAddress Normalize(IPAddress address) => address.IsIPv4MappedToIPv6 ? address.MapToIPv4() : address;

    private sealed record IngressPeer(IPAddress Address, bool IsKnownProxy);
}
