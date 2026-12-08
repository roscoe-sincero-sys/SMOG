using System.Data;
using Dapper;
using Microsoft.Data.SqlClient;

namespace Smog.Web.Infrastructure.Data;

public sealed class PermitExpirationService(IServiceScopeFactory scopes, ILogger<PermitExpirationService> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromMinutes(15));
        do
        {
            try
            {
                using var scope = scopes.CreateScope();
                var connections = scope.ServiceProvider.GetRequiredService<ISqlConnectionFactory>();
                await using var connection = await connections.OpenAsAsync(null, null, stoppingToken);
                await connection.ExecuteAsync(new CommandDefinition("dbo.uspExpirePermitTerms",
                    commandType: CommandType.StoredProcedure, cancellationToken: stoppingToken));
            }
            catch (Exception error) when (error is SqlException or TimeoutException)
            {
                logger.LogWarning(error, "Could not run the permit expiration task.");
            }
        } while (await timer.WaitForNextTickAsync(stoppingToken));
    }
}
