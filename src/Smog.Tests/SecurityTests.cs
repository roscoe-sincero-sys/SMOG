using Microsoft.Extensions.Configuration;
using Smog.Web.Infrastructure.Security;
using Smog.Web.Infrastructure.Web;

namespace Smog.Tests;

public class SecurityTests
{
    private static IConfiguration Config() => new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?>
    {
        ["Security:OtpHmacKey"] = Convert.ToBase64String(new byte[32]),
        ["Security:PiiEncryptionKey"] = Convert.ToBase64String(Enumerable.Range(1, 32).Select(i => (byte)i).ToArray()),
    }).Build();

    [Fact]
    public void PasswordHash_RoundTrips_AndRejectsWrongPassword()
    {
        var hasher = new PasswordHasher();
        var hash = hasher.Hash("correct horse battery staple");
        Assert.StartsWith("PBKDF2-SHA256$600000$", hash);
        Assert.True(hasher.Verify("correct horse battery staple", hash));
        Assert.False(hasher.Verify("Correct horse battery staple", hash));
        Assert.False(hasher.Verify("anything", null));
        Assert.False(hasher.Verify("anything", "garbage"));
    }

    [Fact]
    public void PasswordHash_IsSalted()
    {
        var hasher = new PasswordHasher();
        Assert.NotEqual(hasher.Hash("same password here"), hasher.Hash("same password here"));
    }

    [Theory]
    [InlineData("short", false)]
    [InlineData("aaaaaaaaaaaaaaaa", false)]
    [InlineData("contains-jdoe-name", false)]
    [InlineData("a long enough passphrase", true)]
    public void PasswordPolicy_Validates(string password, bool ok) =>
        Assert.Equal(ok, PasswordPolicy.Validate(password, "jdoe") is null);

    [Fact]
    public void OtpCode_IsSixAlphanumericCharacters_WithoutAmbiguousOnes()
    {
        var otp = new OtpCodeService(Config());
        for (var i = 0; i < 500; i++)
        {
            var code = otp.GenerateCode();
            Assert.Equal(6, code.Length);
            Assert.All(code, c => Assert.Contains(c, OtpCodeService.Alphabet));
            Assert.DoesNotContain('0', code);
            Assert.DoesNotContain('O', code);
            Assert.DoesNotContain('1', code);
            Assert.DoesNotContain('I', code);
        }
    }

    [Fact]
    public void OtpHash_NormalizesInput_AndIsBoundToChallenge()
    {
        var otp = new OtpCodeService(Config());
        var token = Guid.NewGuid();
        Assert.Equal(otp.Hash(token, "K7Q2MZ"), otp.Hash(token, " k7q-2mz "));
        Assert.NotEqual(otp.Hash(token, "K7Q2MZ"), otp.Hash(Guid.NewGuid(), "K7Q2MZ"));
        Assert.NotEqual(otp.Hash(token, "K7Q2MZ"), otp.Hash(token, "K7Q2MY"));
    }

    [Fact]
    public void PiiProtector_RoundTrips_WithRandomNonce()
    {
        var pii = new PiiProtector(Config());
        var a = pii.Protect("123456789");
        var b = pii.Protect("123456789");
        Assert.NotEqual(a, b);
        Assert.Equal("123456789", pii.Unprotect(a));
    }

    [Fact]
    public void PiiProtector_DetectsTampering()
    {
        var pii = new PiiProtector(Config());
        var cipher = pii.Protect("123456789");
        cipher[^1] ^= 0xFF;
        Assert.ThrowsAny<System.Security.Cryptography.CryptographicException>(() => pii.Unprotect(cipher));
    }

    [Theory]
    [InlineData("123-45-6789", "123456789")]
    [InlineData("123 45 6789", "123456789")]
    [InlineData("12345678", null)]
    [InlineData("", null)]
    public void Ssn_Normalizes(string input, string? expected) => Assert.Equal(expected, Ssn.Normalize(input));

    [Fact]
    public void Ssn_Masks() => Assert.Equal("XXX-XX-4421", Ssn.Masked("4421"));

    [Theory]
    [InlineData(2026, 6, 30, 2026)]
    [InlineData(2026, 7, 1, 2027)]
    [InlineData(2026, 12, 4, 2027)]
    public void FiscalYear_StartsJulyFirst(int y, int m, int d, int fy) => Assert.Equal(fy, Fmt.FiscalYear(new DateTime(y, m, d)));

    [Fact]
    public void MaskEmail_HidesLocalPart() => Assert.Equal("j****@example.org", SignInService.MaskEmail("jdoe1@example.org"));
}
