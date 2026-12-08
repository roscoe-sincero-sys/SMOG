using System.Security.Cryptography;

namespace Smog.Web.Infrastructure.Security;

/// <summary>
/// PBKDF2-SHA256 password hashing. Stored format: <c>PBKDF2-SHA256$iterations$salt$hash</c> (Base64), so the work factor
/// can be raised later without invalidating existing hashes.
/// </summary>
public interface IPasswordHasher
{
    string Hash(string password);
    bool Verify(string password, string? storedHash);
    /// <summary>Spends the same time as a real verification, so an unknown user name cannot be detected by timing.</summary>
    void VerifyDummy(string password);
}

public sealed class PasswordHasher : IPasswordHasher
{
    private const string Algorithm = "PBKDF2-SHA256";
    // OWASP Password Storage Cheat Sheet recommendation for PBKDF2-HMAC-SHA256.
    public const int Iterations = 600_000;
    private const int SaltSize = 16;
    private const int HashSize = 32;
    private static readonly string DummyHash = new PasswordHasher().Hash("dummy-password-for-timing");

    public string Hash(string password)
    {
        var salt = RandomNumberGenerator.GetBytes(SaltSize);
        var hash = Rfc2898DeriveBytes.Pbkdf2(password, salt, Iterations, HashAlgorithmName.SHA256, HashSize);
        return $"{Algorithm}${Iterations}${Convert.ToBase64String(salt)}${Convert.ToBase64String(hash)}";
    }

    public bool Verify(string password, string? storedHash)
    {
        if (string.IsNullOrEmpty(storedHash)) return false;

        var parts = storedHash.Split('$');
        if (parts.Length != 4 || parts[0] != Algorithm || !int.TryParse(parts[1], out var iterations) || iterations < 1)
            return false;

        try
        {
            var salt = Convert.FromBase64String(parts[2]);
            var expected = Convert.FromBase64String(parts[3]);
            var actual = Rfc2898DeriveBytes.Pbkdf2(password, salt, iterations, HashAlgorithmName.SHA256, expected.Length);
            return CryptographicOperations.FixedTimeEquals(actual, expected);
        }
        catch (FormatException)
        {
            return false;
        }
    }

    public void VerifyDummy(string password) => Verify(password, DummyHash);
}

public static class PasswordPolicy
{
    public const int MinimumLength = 12;
    public const int MaximumLength = 128;

    /// <summary>NIST SP 800-63B: length over composition rules; reject obvious choices.</summary>
    public static string? Validate(string? password, string? userName)
    {
        if (string.IsNullOrEmpty(password) || password.Length < MinimumLength)
            return $"Use at least {MinimumLength} characters.";
        if (password.Length > MaximumLength)
            return $"Use no more than {MaximumLength} characters.";
        if (!string.IsNullOrEmpty(userName) && password.Contains(userName, StringComparison.OrdinalIgnoreCase))
            return "The password must not contain your user name.";
        if (password.Distinct().Count() < 4)
            return "The password is too repetitive.";
        return null;
    }
}
