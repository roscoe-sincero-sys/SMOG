using Microsoft.Extensions.Configuration.Json;
using Microsoft.Extensions.FileProviders;

namespace Smog.Web.Infrastructure.Data;

public sealed class DatabaseSignatureSettings : IDisposable
{
    private readonly PhysicalFileProvider files;
    private readonly JsonConfigurationProvider settings;

    public DatabaseSignatureSettings(string applicationDirectory, ILogger<DatabaseSignatureSettings> logger)
    {
        files = new PhysicalFileProvider(applicationDirectory);
        settings = new JsonConfigurationProvider(new JsonConfigurationSource
        {
            FileProvider = files,
            Path = "appsettings.json",
            Optional = true,
            ReloadOnChange = true,
            OnLoadException = error =>
            {
                logger.LogWarning("Could not read the deployed appsettings.json for database notifications.");
                error.Ignore = true;
            },
        });
        settings.Load();
    }

    public string? ExpectedSignature
    {
        get
        {
            settings.TryGet("DatabaseSignature", out var value);
            var signature = value?.Trim();
            return signature is { Length: 20 } && signature.All(char.IsAsciiHexDigit) ? signature.ToUpperInvariant() : null;
        }
    }

    public void Dispose()
    {
        settings.Dispose();
        files.Dispose();
    }
}
