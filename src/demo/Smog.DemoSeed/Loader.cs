using System.Data;
using Dapper;
using Microsoft.Data.SqlClient;

namespace Smog.DemoSeed;

/// <summary>
/// Writes the generated records with SqlBulkCopy, in one transaction, keeping the generated ids for licenses and permits
/// (their lineage columns point at each other). CheckConstraints keeps every CHECK and FOREIGN KEY constraint enforced
/// and trusted, so the load is held to the same rules as the application.
/// </summary>
internal static class Loader
{
    public static async Task LoadAsync(SqlConnection conn, Generator g)
    {
        var permitStatus = (await conn.QueryAsync<(string Code, int Id)>("SELECT statusCode, permitStatusId FROM dbo.permitStatus WHERE isDeleted = 0"))
            .ToDictionary(x => x.Code, x => x.Id);
        var licenseStatus = (await conn.QueryAsync<(string Code, int Id)>("SELECT statusCode, licenseStatusId FROM dbo.licenseStatus WHERE isDeleted = 0"))
            .ToDictionary(x => x.Code, x => x.Id);

        await using var tx = conn.BeginTransaction();
        await CopyAsync(conn, tx, "dbo.license", Licenses(g, licenseStatus), keepIdentity: true);
        await CopyAsync(conn, tx, "dbo.permit", Permits(g, permitStatus), keepIdentity: true);
        await CopyAsync(conn, tx, "dbo.workflowEvent", Events(g), keepIdentity: false);
        await CopyAsync(conn, tx, "dbo.bond", Bonds(g), keepIdentity: false);
        await CopyAsync(conn, tx, "dbo.annualReport", Reports(g), keepIdentity: false);
        await CopyAsync(conn, tx, "dbo.blastRecord", Blasts(g), keepIdentity: false);
        await CopyAsync(conn, tx, "dbo.feeReceipt", Receipts(g), keepIdentity: false);
        await CopyAsync(conn, tx, "dbo.violation", Violations(g), keepIdentity: false);
        await tx.CommitAsync();
    }

    private static async Task CopyAsync(SqlConnection conn, SqlTransaction tx, string table, DataTable data, bool keepIdentity)
    {
        var options = SqlBulkCopyOptions.CheckConstraints | (keepIdentity ? SqlBulkCopyOptions.KeepIdentity : 0);
        using var copy = new SqlBulkCopy(conn, options, tx) { DestinationTableName = table, BulkCopyTimeout = 600 };
        foreach (DataColumn c in data.Columns) copy.ColumnMappings.Add(c.ColumnName, c.ColumnName);
        await copy.WriteToServerAsync(data);
        Console.WriteLine($"  {table,-20} {data.Rows.Count,7} rows");
    }

    private static DataTable Table(params (string Name, Type Type)[] columns)
    {
        var t = new DataTable();
        foreach (var (name, type) in columns) t.Columns.Add(name, Nullable.GetUnderlyingType(type) ?? type);
        return t;
    }

    private static object V(object? value) => value switch
    {
        null => DBNull.Value,
        DateOnly d => d.ToDateTime(TimeOnly.MinValue),
        _ => value,
    };

    private static readonly Type S = typeof(string), I = typeof(int), B = typeof(bool), D = typeof(DateTime), M = typeof(decimal), Bin = typeof(byte[]);

    private static DataTable Licenses(Generator g, Dictionary<string, int> status)
    {
        var t = Table(("licenseId", I), ("licenseNumber", S), ("companyName", S), ("controlNumber", I), ("licenseeSsnCipher", Bin),
            ("licenseeSsnLast4", S), ("federalTaxId", S), ("licenseStatusId", I), ("isPaused", B), ("applicationTypeCode", S),
            ("sourceLicenseId", I), ("rootLicenseId", I), ("replacedByLicenseId", I), ("actualEndDate", D), ("applicationDate", D),
            ("expirationDate", D), ("lastActionDate", D), ("createdBy", S), ("createdDateUtc", D), ("modifiedBy", S), ("modifiedDateUtc", D));
        foreach (var l in g.Licenses)
            t.Rows.Add(l.Id, V(l.Number), l.Company, V(l.ControlNumber), V(l.SsnCipher), V(l.SsnLast4), V(l.FederalTaxId), status[l.Status],
                l.IsPaused, l.ApplicationType, V(l.SourceId), V(l.RootId), V(l.ReplacedById), V(l.ActualEnd), V(l.ApplicationDate),
                V(l.Expiration), V(l.LastAction), l.CreatedBy, l.CreatedUtc, l.ModifiedBy, l.ModifiedUtc);
        return t;
    }

    private static DataTable Permits(Generator g, Dictionary<string, int> status)
    {
        var t = Table(("permitId", I), ("permitNumber", S), ("commonName", S), ("permitTypeCode", S), ("licenseId", I), ("countyId", I),
            ("permitStatusId", I), ("isPaused", B), ("applicationTypeCode", S), ("sourcePermitId", I), ("rootPermitId", I),
            ("replacedByPermitId", I), ("actualEndDate", D), ("transferConsentConfirmed", B), ("applicationReceivedDate", D),
            ("reviewerAppUserId", I), ("acreage", M), ("npdesNumber", S), ("sicCode", S), ("effectiveDate", D), ("expirationDate", D),
            ("latitude", M), ("longitude", M), ("ownerFirstName", S), ("ownerLastName", S), ("ownerSsnCipher", Bin), ("ownerSsnLast4", S),
            ("federalTaxId", S), ("wetlandAcres", M), ("blastingRequired", B), ("reforestationRequired", B), ("bondRatePerAcre", M),
            ("createdBy", S), ("createdDateUtc", D), ("modifiedBy", S), ("modifiedDateUtc", D));
        foreach (var p in g.Permits)
            t.Rows.Add(p.Id, V(p.Number), p.CommonName, p.Type, V(p.LicenseId), p.CountyId, status[p.Status], p.IsPaused, p.ApplicationType,
                V(p.SourceId), V(p.RootId), V(p.ReplacedById), V(p.ActualEnd), p.TransferConsent, V(p.ReceivedDate), V(p.ReviewerId),
                p.Acreage, V(p.Npdes), p.Sic, V(p.Effective), V(p.Expiration), p.Latitude, p.Longitude, V(p.OwnerFirst), V(p.OwnerLast),
                V(p.OwnerSsnCipher), V(p.OwnerSsnLast4), V(p.FederalTaxId), p.WetlandAcres, p.Blasting, p.Reforestation, p.BondRate,
                p.CreatedBy, p.CreatedUtc, p.ModifiedBy, p.ModifiedUtc);
        return t;
    }

    private static DataTable Events(Generator g)
    {
        var t = Table(("entityType", S), ("entityId", I), ("fromStatusCode", S), ("toStatusCode", S), ("actionCode", S),
            ("actorAppUserId", I), ("comment", S), ("occurredUtc", D), ("createdBy", S), ("createdDateUtc", D), ("modifiedBy", S),
            ("modifiedDateUtc", D));
        // In time order, so the history's ids follow the dates.
        foreach (var e in g.Events.OrderBy(e => e.OccurredUtc))
            t.Rows.Add(e.EntityType, e.EntityId, V(e.From), e.To, e.Action, V(e.ActorId), V(e.Comment), e.OccurredUtc,
                e.ActorName, e.OccurredUtc, e.ActorName, e.OccurredUtc);
        return t;
    }

    private static DataTable Bonds(Generator g)
    {
        var t = Table(("bondNumber", S), ("permitId", I), ("bondAmount", M), ("issuedBy", S), ("bondTypeCode", S), ("actionTypeCode", S),
            ("issueDate", D), ("bondStatusCode", S), ("decisionCode", S), ("replacementDueDate", D), ("createdBy", S),
            ("createdDateUtc", D), ("modifiedBy", S), ("modifiedDateUtc", D));
        foreach (var b in g.Bonds.OrderBy(b => b.IssueDate))
            t.Rows.Add(b.Number, b.PermitId, b.Amount, b.IssuedBy, b.Type, b.ActionType, V(b.IssueDate), b.Status, b.Decision,
                V(b.ReplacementDue), "reviewer", b.CreatedUtc, b.Status == "RELEASED" ? "mrichardson" : "reviewer", b.ModifiedUtc);
        return t;
    }

    private static DataTable Reports(Generator g)
    {
        var t = Table(("permitId", I), ("reportYear", typeof(short)), ("receivedDate", D), ("tonsMined", M), ("mineralValue", M),
            ("acresDisturbed", M), ("acresReclaimed", M), ("reportStatusCode", S), ("createdBy", S), ("createdDateUtc", D),
            ("modifiedBy", S), ("modifiedDateUtc", D));
        foreach (var r in g.Reports.OrderBy(r => r.ReceivedDate))
        {
            var at = r.ReceivedDate.ToDateTime(new TimeOnly(15, 0));
            t.Rows.Add(r.PermitId, r.Year, V(r.ReceivedDate), V(r.TonsMined), V(r.MineralValue), V(r.AcresDisturbed), V(r.AcresReclaimed),
                r.Status, "reviewer", at, "reviewer", at);
        }
        return t;
    }

    private static DataTable Blasts(Generator g)
    {
        var t = Table(("permitId", I), ("blastLocalDateTime", D), ("ppvPrimary", M), ("ppvSecondary", M), ("ppvTertiary", M),
            ("peakSoundDb", M), ("blastLocation", S), ("createdBy", S), ("createdDateUtc", D), ("modifiedBy", S), ("modifiedDateUtc", D));
        foreach (var b in g.Blasts.OrderBy(b => b.LocalDateTime))
        {
            var at = b.LocalDateTime.AddDays(2);
            t.Rows.Add(b.PermitId, b.LocalDateTime, b.Ppv1, b.Ppv2, b.Ppv3, b.PeakSound, b.Location, "reviewer", at, "reviewer", at);
        }
        return t;
    }

    private static DataTable Receipts(Generator g)
    {
        var t = Table(("receiptNumber", S), ("receiptTypeCode", S), ("amount", M), ("receivedDate", D), ("receiptStatusCode", S),
            ("permitId", I), ("licenseId", I), ("notes", S), ("createdBy", S), ("createdDateUtc", D), ("modifiedBy", S), ("modifiedDateUtc", D));
        foreach (var r in g.Receipts.OrderBy(r => r.Number))
        {
            var at = r.ReceivedDate.ToDateTime(new TimeOnly(16, 0));
            t.Rows.Add(r.Number, r.Type, r.Amount, V(r.ReceivedDate), "PROCESSED", V(r.PermitId), V(r.LicenseId), r.Notes,
                "reviewer", at, "reviewer", at);
        }
        return t;
    }

    private static DataTable Violations(Generator g)
    {
        var t = Table(("violationNumber", S), ("permitId", I), ("reason", S), ("penaltyAmount", M), ("violationStatusCode", S),
            ("issuedDate", D), ("dueDate", D), ("resolvedDate", D), ("createdBy", S), ("createdDateUtc", D), ("modifiedBy", S),
            ("modifiedDateUtc", D));
        foreach (var v in g.Violations.OrderBy(v => v.IssuedDate))
            t.Rows.Add(v.Number, v.PermitId, v.Reason, v.Penalty, v.Status, V(v.IssuedDate), V(v.DueDate), V(v.ResolvedDate),
                "inspector", v.IssuedDate.ToDateTime(new TimeOnly(14, 0)), "inspector", (v.ResolvedDate ?? v.IssuedDate).ToDateTime(new TimeOnly(14, 0)));
        return t;
    }
}
