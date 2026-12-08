using System.Security.Cryptography;
using System.Text;

namespace Smog.Web.Infrastructure.Security;

/// <summary>
/// Generates and hashes the six-character alphanumeric one-time sign-in codes. Codes use upper-case letters and digits
/// without the easily confused 0/O and 1/I, giving 32^6 (about 1.07 billion) possibilities; with five attempts per
/// code and a five-minute lifetime that is far beyond guessing. Only an HMAC of the code is stored.
/// </summary>
public interface IOtpCodeService
{
    int CodeLength { get; }
    TimeSpan Lifetime { get; }
    int MaxAttempts { get; }
    string GenerateCode();
    byte[] Hash(Guid challengeToken, string code);
    string Normalize(string? code);
}

public sealed class OtpCodeService : IOtpCodeService
{
    public const string Alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
    private readonly byte[] _key;

    public OtpCodeService(IConfiguration configuration)
    {
        var key = configuration["Security:OtpHmacKey"];
        if (string.IsNullOrWhiteSpace(key))
            throw new InvalidOperationException("Security:OtpHmacKey is not configured (Base64, at least 32 bytes).");
        _key = Convert.FromBase64String(key);
        if (_key.Length < 32) throw new InvalidOperationException("Security:OtpHmacKey must be at least 32 bytes.");

        Lifetime = TimeSpan.FromMinutes(configuration.GetValue("Security:OtpLifetimeMinutes", 5));
        MaxAttempts = configuration.GetValue("Security:OtpMaxAttempts", 5);
    }

    public int CodeLength => 6;
    public TimeSpan Lifetime { get; }
    public int MaxAttempts { get; }

    public string GenerateCode() => new(RandomNumberGenerator.GetItems<char>(Alphabet, CodeLength));

    /// <summary>The challenge token is mixed in so the same code under two challenges hashes differently.</summary>
    public byte[] Hash(Guid challengeToken, string code) =>
        HMACSHA256.HashData(_key, Encoding.UTF8.GetBytes($"{challengeToken:N}:{Normalize(code)}"));

    /// <summary>Accepts pasted codes with spaces or dashes and lower-case letters.</summary>
    public string Normalize(string? code) =>
        new((code ?? string.Empty).Where(char.IsLetterOrDigit).Select(char.ToUpperInvariant).ToArray());
}
