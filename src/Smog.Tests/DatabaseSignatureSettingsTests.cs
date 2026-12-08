using System.Diagnostics;
using Microsoft.Extensions.Logging.Abstractions;
using Smog.Web.Infrastructure.Data;

namespace Smog.Tests;

public class DatabaseSignatureSettingsTests
{
    [Fact]
    public async Task ReloadsSignatureFromDeployedAppsettings()
    {
        var deployment = Directory.CreateTempSubdirectory("smog-signature-");
        try
        {
            var appsettings = Path.Combine(deployment.FullName, "appsettings.json");
            File.WriteAllText(appsettings, """{ "DatabaseSignature": " 0123456789abcdef0123 " }""");
            File.WriteAllText(Path.Combine(deployment.FullName, "appsettings.Development.json"),
                """{ "DatabaseSignature": "00000000000000000000" }""");
            using var settings = new DatabaseSignatureSettings(deployment.FullName, NullLogger<DatabaseSignatureSettings>.Instance);
            Assert.Equal("0123456789ABCDEF0123", settings.ExpectedSignature);

            const string updated = "FEDCBA9876543210FEDC";
            File.WriteAllText(appsettings, """{ "DatabaseSignature": "FEDCBA9876543210FEDC" }""");
            var elapsed = Stopwatch.StartNew();
            while (settings.ExpectedSignature != updated && elapsed.Elapsed < TimeSpan.FromSeconds(8))
                await Task.Delay(50);

            Assert.Equal(updated, settings.ExpectedSignature);
        }
        finally
        {
            deployment.Delete(recursive: true);
        }
    }
}
