using System.Security.Cryptography;
using System.Text;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.FileProviders;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Options;
using Smog.Web.Infrastructure.Auditing;

namespace Smog.Tests;

/// <summary>The audit trail's own safeguards: what it refuses to store, and how it makes missing events visible.</summary>
public class AuditLoggingTests
{
    [Theory]
    [InlineData("q=\"999-12-3456\"", "q=\"[redacted]\"")]
    [InlineData("owner 999123456 smith", "owner [redacted] smith")]
    [InlineData("999 12 3456", "[redacted]")]
    [InlineData("permit 27-SP-0001", "permit 27-SP-0001")]          // permit numbers are not SSN-shaped
    [InlineData("tax id 12-3456789", "tax id 12-3456789")]          // nor is an EIN
    [InlineData("1234567890", "1234567890")]                        // ten digits is not an SSN
    public void AuditText_RedactsSsnShapedValues(string input, string expected) =>
        Assert.Equal(expected, AuditText.Clean(input, 2000));

    [Fact]
    public void AuditText_RemovesControlCharacters_SoAValueCannotForgeALine()
    {
        var forged = "bob" + (char)13 + (char)10 + "2026-12-05 LOGIN_PASSWORD_OK admin" + (char)0x2028 + "x" + (char)0;
        var cleaned = AuditText.Clean(forged, 2000)!;
        Assert.DoesNotContain(cleaned, c => c == 13 || c == 10 || c == 0x2028 || c == 0);
    }

    [Fact]
    public void AuditText_Truncates() => Assert.Equal(10, AuditText.Clean(new string('a', 50), 10)!.Length);

    [Fact]
    public void SessionRef_IsAOneWayPrefix_MatchingTheSqlExpression()
    {
        var token = Convert.ToHexString(RandomNumberGenerator.GetBytes(16));
        var reference = ActivityHttpContextExtensions.SessionRef(token)!;
        Assert.Equal(16, reference.Length);
        Assert.DoesNotContain(reference, token);
        // CONVERT (CHAR (16), HASHBYTES ('SHA2_256', sessionToken), 2) over the CHAR(32) ASCII token.
        Assert.Equal(Convert.ToHexString(SHA256.HashData(Encoding.ASCII.GetBytes(token)))[..16], reference);
        Assert.Null(ActivityHttpContextExtensions.SessionRef(null));
    }

    [Fact]
    public void UnknownUserName_IsPseudonymous_StableAndCaseInsensitive()
    {
        var config = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["Security:OtpHmacKey"] = Convert.ToBase64String(new byte[32]),
        }).Build();
        var p = new AuditPseudonyms(config);
        var typed = "Correct-Horse-Battery-9";   // e.g. a password typed into the user name box
        var a = p.UnknownUserName(typed);
        Assert.StartsWith("unknown:", a);
        Assert.DoesNotContain("Horse", a, StringComparison.OrdinalIgnoreCase);
        Assert.Equal(a, p.UnknownUserName(" correct-horse-battery-9 "));
        Assert.NotEqual(a, p.UnknownUserName("someone-else"));
    }

    [Fact]
    public void Queue_NumbersEveryEvent_AndCountsWhatDoesNotFit()
    {
        var queue = new ActivityQueue(new FakeEnvironment(), Options.Create(new AuditOptions { QueueCapacity = 1_000 }));
        for (var i = 0; i < 1_005; i++) queue.Enqueue(new ActivityEvent { EventType = ActivityTypes.PageView });

        var read = new List<ActivityEvent>();
        while (queue.Reader.TryRead(out var e)) read.Add(e);

        Assert.Equal(1_000, read.Count);
        Assert.Equal(Enumerable.Range(1, 1_000).Select(i => (long)i), read.Select(e => e.SequenceNumber));
        Assert.All(read, e => Assert.Equal(queue.InstanceId, e.InstanceId));
        Assert.Equal(5, queue.LostTotal);
        var lost = queue.TakeLost();
        Assert.Equal(5, lost!.Value.Count);
        Assert.Null(queue.TakeLost());          // reported once
    }

    [Fact]
    public void ServerIssuedTraceIds_IgnoresInboundTraceparent()
    {
        var propagator = new ServerIssuedTraceIds();
        propagator.ExtractTraceIdAndState(new object(), (object? _, string name, out string? value, out IEnumerable<string>? values) =>
        {
            value = name == "traceparent" ? "00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01" : null;
            values = null;
        }, out var traceId, out var traceState);
        Assert.Null(traceId);
        Assert.Null(traceState);
    }

    [Fact]
    public void PiiReveal_IsRecordedAsAFullDisclosure_UnlessToldOtherwise()
    {
        var http = new Microsoft.AspNetCore.Http.DefaultHttpContext();
        http.Audit(ActivityTypes.PiiReveal, "PERMIT", 7);
        Assert.Equal(Disclosures.Full, http.Activity().Disclosure);

        var none = new Microsoft.AspNetCore.Http.DefaultHttpContext();
        none.Audit(ActivityTypes.PiiReveal, "PERMIT", 7, disclosure: Disclosures.None);
        Assert.Equal(Disclosures.None, none.Activity().Disclosure);
    }

    private sealed class FakeEnvironment : IHostEnvironment
    {
        public string EnvironmentName { get; set; } = "Test";
        public string ApplicationName { get; set; } = "Smog.Tests";
        public string ContentRootPath { get; set; } = Path.GetTempPath();
        public IFileProvider ContentRootFileProvider { get; set; } = new NullFileProvider();
    }
}
