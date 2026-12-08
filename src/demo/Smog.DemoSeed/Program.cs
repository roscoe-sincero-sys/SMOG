using System.Data;
using System.Security.Cryptography;
using System.Text.Json;
using Dapper;
using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Configuration;
using Smog.Web.Infrastructure.Security;

namespace Smog.DemoSeed;

/// <summary>
/// Fills a freshly deployed, empty SMOG database with the demonstration accounts and records. Run through
/// ../New-DemoDatabase.ps1, which creates the database first. See ../README.md.
///
/// Usage: dotnet run --project src/demo/Smog.DemoSeed -- --server .\PORTAL --database SMOG_Demo [--seed 20261207]
/// </summary>
internal static class Entry
{
    private sealed record DemoAccount(string UserName, string DisplayName, string Email, string JobTitle, string RoleCode);

    // The people in the demo (requirements: the demo seeding request of 2026-12-07).
    private static readonly DemoAccount[] Accounts =
    [
        new("rsincero", "roscoe sincero", "roscoe.sincero@smog.gov", "IT Lead Developer", "ADMIN"),
        new("mstrata", "Morgan Strata", "Morgan.Strata@smog.gov", "IT Business Analysis", "ADMIN"),
        new("cridge", "Casey Ridge", "Casey.Ridge@smog.gov", "IT Project Manager", "ADMIN"),
        new("dbedrock", "Dana Bedrock", "Dana.Bedrock@smog.gov", "Division Chief", "MANAGER"),
        new("eslate", "Ellis Slate", "Ellis.Slate@smog.gov", "Program Administrator", "MANAGER"),
        new("supervisor", "Supervisor", "supervisor@smog.gov", "Supervisor", "SUPERVISOR"),
        new("reviewer", "Reviewer", "reviewer@smog.gov", "Permit Writer", "PERMIT"),
        new("inspector", "Inspector", "inspector@smog.gov", "Inspector", "INSPECTOR"),
    ];

    // The two roles the built-in set does not have: who may change what, by module.
    private static readonly (string Code, string Name, string Description, string[] Permissions)[] DemoRoles =
    [
        ("PERMIT", "Permit", "Creates, changes and deletes permits, licenses and financial records. Reads compliance records.",
            ["read", "permits", "licenses", "financials", "compliance",
             "permits.insert", "permits.update", "permits.delete", "licenses.insert", "licenses.update", "licenses.delete",
             "financials.insert", "financials.update", "financials.delete"]),
        ("INSPECTOR", "Inspector", "Creates, changes and deletes financial and compliance records. Reads permits and licenses.",
            ["read", "permits", "licenses", "financials", "compliance",
             "financials.insert", "financials.update", "financials.delete", "compliance.insert", "compliance.update", "compliance.delete"]),
    ];

    public static async Task<int> Main(string[] args)
    {
        try
        {
            var options = Args(args);
            var server = options.GetValueOrDefault("server") ?? throw new ArgumentException("--server is required.");
            var database = options.GetValueOrDefault("database") ?? throw new ArgumentException("--database is required.");
            var seed = int.Parse(options.GetValueOrDefault("seed") ?? "20261207");
            var web = options.GetValueOrDefault("web") ?? FindWebProject();
            var signIns = options.GetValueOrDefault("sign-ins") ?? Path.Combine(web, "App_Data", "Demo-sign-ins.json");

            // The web application's own settings and user secrets, so SSNs are encrypted with the key it will use.
            var configuration = new ConfigurationBuilder()
                .AddJsonFile(Path.Combine(web, "appsettings.json"), optional: false)
                .AddJsonFile(Path.Combine(web, "appsettings.Development.json"), optional: true)
                .AddUserSecrets(typeof(PasswordHasher).Assembly, optional: true)
                .AddEnvironmentVariables()
                .Build();
            var pii = new PiiProtector(configuration);
            var hasher = new PasswordHasher();

            // A maintenance connection (Windows sign-in, db_owner): the demo records are history, written with their
            // original dates, which the application's procedures would stamp with today.
            var connectionString = new SqlConnectionStringBuilder
            {
                DataSource = server, InitialCatalog = database, IntegratedSecurity = true, TrustServerCertificate = true,
                ApplicationName = "SMOG demo seed",
            }.ConnectionString;

            await using (var check = new SqlConnection(connectionString))
            {
                await check.OpenAsync();
                var existing = await check.QuerySingleAsync<int>(
                    "SELECT (SELECT COUNT (*) FROM auth.appUser) + (SELECT COUNT (*) FROM dbo.license) + (SELECT COUNT (*) FROM dbo.permit);");
                if (existing > 0)
                    throw new InvalidOperationException($"{database} is not empty. The demo needs a freshly deployed database (New-DemoDatabase.ps1 -Recreate).");
            }

            Console.WriteLine($"Creating {Accounts.Length} accounts and 2 roles ...");
            var (users, passwords) = await CreateAccountsAsync(connectionString, hasher);

            Console.WriteLine("Generating records ...");
            await using var conn = new SqlConnection(connectionString);
            await conn.OpenAsync();
            var counties = (await conn.QueryAsync<County>("SELECT countyId AS Id, fipsCode AS Fips, countyName AS Name FROM dbo.county WHERE isDeleted = 0")).AsList();
            var today = DateOnly.FromDateTime(TimeZoneInfo.ConvertTimeFromUtc(DateTime.UtcNow, FindEastern()));
            var generator = new Generator(seed, today, users, counties, pii);
            generator.Build();

            Console.WriteLine("Loading records ...");
            await Loader.LoadAsync(conn, generator);

            // Bring the number counters level with the numbers just loaded, so the next permit, license, receipt and
            // notice the application issues continue from them.
            await RunScriptAsync(conn, Path.Combine(web, "..", "database", "60_referenceData", "6020_identifierSequenceCatchUp.sql"));

            Directory.CreateDirectory(Path.GetDirectoryName(signIns)!);
            await File.WriteAllTextAsync(signIns, JsonSerializer.Serialize(new
            {
                database,
                created = DateTime.Now.ToString("yyyy-MM-dd HH:mm"),
                signInCode = "In Development, each sign-in code is written to the SMOG server console instead of being e-mailed.",
                accounts = passwords.Select(p => new { userName = p.Key, role = Accounts.First(a => a.UserName == p.Key).RoleCode, password = p.Value }),
            }, new JsonSerializerOptions { WriteIndented = true }));

            await Summary(conn, signIns);
            return 0;
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine($"Demo seed failed: {ex.Message}");
            return 1;
        }
    }

    /// <summary>Accounts and roles through the application's own procedures, so the usual rules apply. The first
    /// administrator is the bootstrap account; everything after is done as that administrator.</summary>
    private static async Task<(DemoUsers Users, Dictionary<string, string> Passwords)> CreateAccountsAsync(string connectionString, PasswordHasher hasher)
    {
        var ids = new Dictionary<string, int>();
        var passwords = new Dictionary<string, string>();
        await using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        async Task CreateAsync(DemoAccount a)
        {
            var (id, _) = await conn.QuerySingleAsync<(int, int)>("auth.uspSaveUser", new
            {
                userName = a.UserName, displayName = a.DisplayName, email = a.Email, jobTitle = a.JobTitle, roleCode = a.RoleCode, isActive = true,
            }, commandType: CommandType.StoredProcedure);
            var password = NewPassword();
            await conn.ExecuteAsync("auth.uspSetUserPassword", new { appUserId = id, passwordHash = hasher.Hash(password) },
                commandType: CommandType.StoredProcedure);
            ids[a.UserName] = id;
            passwords[a.UserName] = password;
        }

        await CreateAsync(Accounts[0]);
        await conn.ExecuteAsync("EXEC sys.sp_set_session_context N'AppUserId', @id; EXEC sys.sp_set_session_context N'AppUser', @name;",
            new { id = ids[Accounts[0].UserName], name = Accounts[0].UserName });

        foreach (var role in DemoRoles)
            await conn.ExecuteAsync("auth.uspSaveRole", new
            {
                roleCode = role.Code, roleName = role.Name, roleDescription = role.Description, seesAllCounties = true,
                permissionCodesJson = JsonSerializer.Serialize(role.Permissions), countyIdsJson = "[]",
            }, commandType: CommandType.StoredProcedure);

        foreach (var account in Accounts.Skip(1)) await CreateAsync(account);
        return (new DemoUsers(ids), passwords);
    }

    private static async Task RunScriptAsync(SqlConnection conn, string path)
    {
        var script = await File.ReadAllTextAsync(path);
        foreach (var batch in System.Text.RegularExpressions.Regex.Split(script, @"^\s*GO\s*$", System.Text.RegularExpressions.RegexOptions.Multiline))
            if (!string.IsNullOrWhiteSpace(batch)) await conn.ExecuteAsync(batch, commandTimeout: 300);
    }

    private static async Task Summary(SqlConnection conn, string signIns)
    {
        Console.WriteLine();
        foreach (var (title, sql) in new[]
        {
            ("Licenses by status", "SELECT s.statusName + CASE WHEN l.replacedByLicenseId IS NOT NULL THEN ' (superseded)' WHEN l.isPaused = 1 THEN ' (paused)' ELSE '' END AS k, COUNT (*) AS n FROM dbo.license l JOIN dbo.licenseStatus s ON s.licenseStatusId = l.licenseStatusId GROUP BY s.statusName + CASE WHEN l.replacedByLicenseId IS NOT NULL THEN ' (superseded)' WHEN l.isPaused = 1 THEN ' (paused)' ELSE '' END ORDER BY 2 DESC"),
            ("Permits by status", "SELECT s.statusName + CASE WHEN p.isPaused = 1 THEN ' (paused)' ELSE '' END AS k, COUNT (*) AS n FROM dbo.permit p JOIN dbo.permitStatus s ON s.permitStatusId = p.permitStatusId GROUP BY s.statusName + CASE WHEN p.isPaused = 1 THEN ' (paused)' ELSE '' END ORDER BY 2 DESC"),
            ("Permits by application type", "SELECT applicationTypeCode AS k, COUNT (*) AS n FROM dbo.permit GROUP BY applicationTypeCode ORDER BY 2 DESC"),
            ("Other records", "SELECT 'Bonds' AS k, COUNT (*) AS n FROM dbo.bond UNION ALL SELECT 'Annual reports', COUNT (*) FROM dbo.annualReport UNION ALL SELECT 'Fee receipts', COUNT (*) FROM dbo.feeReceipt UNION ALL SELECT 'Blast records', COUNT (*) FROM dbo.blastRecord UNION ALL SELECT 'Notices of violation', COUNT (*) FROM dbo.violation UNION ALL SELECT 'Permits with a notice', COUNT (DISTINCT permitId) FROM dbo.violation UNION ALL SELECT 'Workflow events', COUNT (*) FROM dbo.workflowEvent"),
        })
        {
            Console.WriteLine(title);
            foreach (var row in await conn.QueryAsync<(string K, int N)>(sql)) Console.WriteLine($"  {row.K,-32} {row.N,6}");
        }
        Console.WriteLine();
        Console.WriteLine($"Passwords for the demo accounts: {signIns}");
    }

    private static string NewPassword()
    {
        // 24 random characters; no look-alikes, so they can be read off the screen.
        const string alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789";
        return new string(RandomNumberGenerator.GetItems<char>(alphabet, 24));
    }

    private static Dictionary<string, string> Args(string[] args)
    {
        var map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        for (var i = 0; i < args.Length - 1; i++)
            if (args[i].StartsWith("--", StringComparison.Ordinal)) map[args[i][2..]] = args[++i];
        return map;
    }

    private static string FindWebProject()
    {
        for (var dir = new DirectoryInfo(AppContext.BaseDirectory); dir is not null; dir = dir.Parent)
        {
            var candidate = Path.Combine(dir.FullName, "Smog.Web", "Smog.Web.csproj");
            if (File.Exists(candidate)) return Path.GetDirectoryName(candidate)!;
        }
        throw new InvalidOperationException("Could not find src/Smog.Web; pass --web <path>.");
    }

    private static TimeZoneInfo FindEastern()
    {
        try { return TimeZoneInfo.FindSystemTimeZoneById("America/New_York"); }
        catch (TimeZoneNotFoundException) { return TimeZoneInfo.FindSystemTimeZoneById("Eastern Standard Time"); }
    }
}
