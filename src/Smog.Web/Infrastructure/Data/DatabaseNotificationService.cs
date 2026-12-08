using Dapper;
using Microsoft.Data.SqlClient;
using Smog.Web.Infrastructure.Security;
using Smog.Web.Models;

namespace Smog.Web.Infrastructure.Data;

public sealed class DatabaseNotificationService(ISqlConnectionFactory connections, ICurrentUser user,
    IConfiguration configuration, DatabaseSignatureSettings signatureSettings, ILogger<DatabaseNotificationService> logger)
{
    public async Task<bool> HasChangedAsync(CancellationToken cancellationToken)
    {
        var expected = signatureSettings.ExpectedSignature;
        if (expected is null) return false;

        var current = await ReadAsync(async token =>
        {
            await using var connection = await connections.OpenAsAsync(null, null, token);
            return await connection.QuerySingleOrDefaultAsync<string>(new CommandDefinition("util.uspGetDatabaseSignature",
                commandType: System.Data.CommandType.StoredProcedure, cancellationToken: token));
        }, cancellationToken);
        return current is not null && !string.Equals(expected, current, StringComparison.OrdinalIgnoreCase);
    }

    public Task<DatabaseNotificationInbox?> GetInboxAsync(int pageNumber, int pageSize, CancellationToken cancellationToken,
        long? readThroughId = null)
    {
        if (!user.IsAuthenticated || string.IsNullOrEmpty(user.SessionId)) return Task.FromResult<DatabaseNotificationInbox?>(null);

        var expected = signatureSettings.ExpectedSignature;
        return ReadAsync<DatabaseNotificationInbox>(async token =>
        {
            await using var connection = await connections.OpenAsync(token);
            await using var result = await connection.QueryMultipleAsync(new CommandDefinition("util.uspGetDatabaseNotifications", new
            {
                sessionToken = user.SessionId, expectedSignature = expected,
                absoluteLifetimeMinutes = configuration.GetValue("Security:AbsoluteSessionLifetimeMinutes", 720),
                pageNumber, pageSize, readThroughId,
            }, commandType: System.Data.CommandType.StoredProcedure, cancellationToken: token));
            var state = await result.ReadSingleAsync<DatabaseNotificationState>();
            var notifications = new PagedResult<DatabaseNotification>
            {
                Items = (await result.ReadAsync<DatabaseNotification>()).AsList(),
                TotalCount = state.TotalCount, PageNumber = state.PageNumber, PageSize = state.PageSize,
            };
            return new DatabaseNotificationInbox(expected is not null, state.HasBaseline, state.HasChanged,
                state.HasUnread, notifications);
        }, cancellationToken);
    }

    private async Task<T?> ReadAsync<T>(Func<CancellationToken, Task<T?>> read, CancellationToken cancellationToken) where T : class
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        deadline.CancelAfter(TimeSpan.FromSeconds(3));
        try
        {
            return await read(deadline.Token);
        }
        catch (Exception error) when (error is SqlException or TimeoutException
            || error is OperationCanceledException && !cancellationToken.IsCancellationRequested)
        {
            logger.LogWarning(error, "Database notifications are unavailable.");
            return null;
        }
    }

    private sealed class DatabaseNotificationState
    {
        public bool HasBaseline { get; set; }
        public bool HasChanged { get; set; }
        public bool HasUnread { get; set; }
        public int TotalCount { get; set; }
        public int PageNumber { get; set; }
        public int PageSize { get; set; }
    }
}
