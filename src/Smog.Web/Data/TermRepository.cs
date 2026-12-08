using System.Data;
using Dapper;
using Smog.Web.Infrastructure.Data;
using Smog.Web.Models;

namespace Smog.Web.Data;

public sealed class TermRepository(ISqlConnectionFactory connections) : RepositoryBase(connections)
{
    public Task<int> StartAsync(string entityType, FollowUpForm form) =>
        QuerySingleAsync<int>("dbo.uspStartFollowUpApplication", new
        {
            entityType, form.ApplicationTypeCode, form.SourceId, form.LicenseeId, form.DestinationLicenseId,
            form.TransferConsentConfirmed, form.ReceivedDate, form.ProposedExpirationDate, form.SubmissionKey,
        });

    public Task<(List<FollowUpLicensee> Licensees, List<FollowUpPermit> Permits)> GetChoicesAsync(int? licenseeId) =>
        QueryMultipleAsync("dbo.uspGetFollowUpChoices", new { licenseeId }, async results => (
            (await results.ReadAsync<FollowUpLicensee>()).AsList(),
            (await results.ReadAsync<FollowUpPermit>()).AsList()));

    public Task<List<TermHistoryItem>> GetHistoryAsync(string entityType, int entityId) =>
        QueryAsync<TermHistoryItem>("dbo.uspGetTermHistory", new { entityType, entityId });

    public Task ManagePermitAsync(int permitId, PermitTermForm form) => DbErrors.Translate(async () =>
    {
        await using var connection = await Connections.OpenAsync();
        return await connection.ExecuteAsync("dbo.uspManagePermitTerm",
            new { permitId, form.Action, form.ExtensionEndDate }, commandType: CommandType.StoredProcedure);
    });
}
