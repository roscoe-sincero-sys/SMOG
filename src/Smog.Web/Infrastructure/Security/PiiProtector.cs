using System.Security.Cryptography;
using System.Text;

namespace Smog.Web.Infrastructure.Security;

/// <summary>
/// Encrypts Social Security numbers at rest with AES-256-GCM before they reach the database. The database stores the
/// ciphertext and the last four digits for masked display; only the reveal procedures return the ciphertext, and only
/// to roles with canRevealPii.
/// Format: version (1 byte) | nonce (12) | tag (16) | ciphertext.
/// </summary>
public interface IPiiProtector
{
    byte[] Protect(string plaintext);
    string Unprotect(byte[] cipher);
}

public sealed class PiiProtector : IPiiProtector
{
    private const byte Version = 1;
    private const int NonceSize = 12;
    private const int TagSize = 16;
    private readonly byte[] _key;

    public PiiProtector(IConfiguration configuration)
    {
        var key = configuration["Security:PiiEncryptionKey"];
        if (string.IsNullOrWhiteSpace(key))
            throw new InvalidOperationException("Security:PiiEncryptionKey is not configured (Base64, 32 bytes).");
        _key = Convert.FromBase64String(key);
        if (_key.Length != 32) throw new InvalidOperationException("Security:PiiEncryptionKey must be exactly 32 bytes.");
    }

    public byte[] Protect(string plaintext)
    {
        var data = Encoding.UTF8.GetBytes(plaintext);
        var output = new byte[1 + NonceSize + TagSize + data.Length];
        output[0] = Version;
        var nonce = output.AsSpan(1, NonceSize);
        RandomNumberGenerator.Fill(nonce);
        using var aes = new AesGcm(_key, TagSize);
        aes.Encrypt(nonce, data, output.AsSpan(1 + NonceSize + TagSize), output.AsSpan(1 + NonceSize, TagSize));
        return output;
    }

    public string Unprotect(byte[] cipher)
    {
        if (cipher.Length < 1 + NonceSize + TagSize || cipher[0] != Version)
            throw new CryptographicException("Unrecognized protected value.");
        var plain = new byte[cipher.Length - 1 - NonceSize - TagSize];
        using var aes = new AesGcm(_key, TagSize);
        aes.Decrypt(cipher.AsSpan(1, NonceSize), cipher.AsSpan(1 + NonceSize + TagSize), cipher.AsSpan(1 + NonceSize, TagSize), plain);
        return Encoding.UTF8.GetString(plain);
    }
}

public static class Ssn
{
    /// <summary>Returns the nine digits of a well-formed SSN, or null.</summary>
    public static string? Normalize(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)) return null;
        var digits = new string(value.Where(char.IsDigit).ToArray());
        return digits.Length == 9 ? digits : null;
    }

    public static string Format(string digits) => $"{digits[..3]}-{digits[3..5]}-{digits[5..]}";

    public static string Masked(string? last4) => string.IsNullOrEmpty(last4) ? "Not on file" : $"XXX-XX-{last4}";
}
