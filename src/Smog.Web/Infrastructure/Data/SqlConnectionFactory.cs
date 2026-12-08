using System.Data;
using Microsoft.Data.SqlClient;
using Smog.Web.Infrastructure.Security;

namespace Smog.Web.Infrastructure.Data;

/// <summary>
/// Opens SQL Server connections for the current request and stamps them with the signed-in user's identity
/// (SESSION_CONTEXT AppUserId and AppUser). Row-level security, the audit triggers and the authorization checks in
/// the stored procedures all read those keys, so every connection the application uses must come from here.
/// </summary>
public interface ISqlConnectionFactory
{
    /// <summary>Opens a connection carrying the current user's identity (none when nobody is signed in).</summary>
    Task<SqlConnection> OpenAsync(CancellationToken cancellationToken = default);

    /// <summary>Opens a connection carrying an explicit identity. Used by sign-in, seeding and background work.</summary>
    Task<SqlConnection> OpenAsAsync(int? appUserId, string? userName, CancellationToken cancellationToken = default);

    /// <summary>Opens a connection for a background job with no user, naming the job in SESSION_CONTEXT (N'SystemTask').
    /// Only procedures that check for that task name (see <see cref="SystemTasks"/>) treat it as authorization.</summary>
    Task<SqlConnection> OpenForSystemTaskAsync(string taskName, CancellationToken cancellationToken = default);
}

public static class SystemTasks
{
    /// <summary>The security-alert job; logs.uspGetUnusualActivity accepts it in place of the viewAudit permission.</summary>
    public const string SecurityAlerts = "SECURITY_ALERTS";
}

public sealed class SqlConnectionFactory(IConfiguration configuration, ICurrentUser currentUser) : ISqlConnectionFactory
{
    /// <summary>The program name every connection reports. The SQL Server Audit (database/95_serverAudit) leaves out the
    /// application login's records under this name and records that login used from any other program.</summary>
    public const string ApplicationName = "SMOG Web";

    private readonly string _connectionString = new SqlConnectionStringBuilder(configuration.GetConnectionString("Smog")
        ?? throw new InvalidOperationException("Connection string 'Smog' is not configured.")) { ApplicationName = ApplicationName }.ConnectionString;

    public Task<SqlConnection> OpenAsync(CancellationToken cancellationToken = default) =>
        OpenAsAsync(currentUser.AppUserId, currentUser.UserName, cancellationToken);

    public async Task<SqlConnection> OpenAsAsync(int? appUserId, string? userName, CancellationToken cancellationToken = default)
    {
        var connection = new SqlConnection(_connectionString);
        await connection.OpenAsync(cancellationToken);

        if (appUserId is not null)
        {
            // @read_only = 1: nothing later on this connection can overwrite the identity. Pooled connections are
            // reset (sp_reset_connection) before reuse, which clears session context, so identities never leak
            // between requests.
            await using var command = connection.CreateCommand();
            command.CommandText =
                "EXEC sys.sp_set_session_context @key = N'AppUserId', @value = @appUserId, @read_only = 1;" +
                "EXEC sys.sp_set_session_context @key = N'AppUser', @value = @appUser, @read_only = 1;";
            command.Parameters.Add(new SqlParameter("@appUserId", SqlDbType.Int) { Value = appUserId.Value });
            command.Parameters.Add(new SqlParameter("@appUser", SqlDbType.NVarChar, 255) { Value = (object?)userName ?? DBNull.Value });
            await command.ExecuteNonQueryAsync(cancellationToken);
        }

        return connection;
    }

    public async Task<SqlConnection> OpenForSystemTaskAsync(string taskName, CancellationToken cancellationToken = default)
    {
        var connection = new SqlConnection(_connectionString);
        await connection.OpenAsync(cancellationToken);
        await using var command = connection.CreateCommand();
        command.CommandText = "EXEC sys.sp_set_session_context @key = N'SystemTask', @value = @task, @read_only = 1;";
        command.Parameters.Add(new SqlParameter("@task", SqlDbType.NVarChar, 50) { Value = taskName });
        await command.ExecuteNonQueryAsync(cancellationToken);
        return connection;
    }
}
