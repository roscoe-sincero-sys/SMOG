using Smog.Web.Infrastructure.Security;

namespace Smog.DemoSeed;

public sealed record County(int Id, string Fips, string Name);

/// <summary>The demo accounts' ids, by user name, as the database assigned them.</summary>
public sealed record DemoUsers(IReadOnlyDictionary<string, int> Ids)
{
    public int Id(string userName) => Ids[userName];
}

/// <summary>
/// Builds a realistic registry in memory: operators and their license terms, permits with their renewal, transfer and
/// modification history, every workflow step (with pauses, withdrawals and denials), and the bonds, annual reports,
/// fee receipts, blast records and notices of violation that go with them. All dates are relative to <c>today</c>, so
/// the demo looks current whenever it is built. A fixed random seed gives the same shape on every run.
/// The rules are described in plain words in ../README.md.
/// </summary>
public sealed class Generator
{
    // ---- Targets (README: "What gets created") ----------------------------------------------------------------------
    private const int LicenseRows = 500;
    private const int NewLicenseApplications = 55;      // 11% of rows
    private const int PendingLicenseRenewals = 20;      // 4%: together 15% of license rows are in progress
    private const int ActiveOperators = 235;
    private const int ExpiredOperators = 50;
    private const int LicenseTermYears = 3;
    private const int PermitTermYears = 5;

    private static readonly TimeZoneInfo Eastern = FindEastern();
    private readonly Random _rnd;
    private readonly DateOnly _today;
    private readonly DemoUsers _users;
    private readonly IReadOnlyList<County> _counties;
    private readonly IPiiProtector _pii;
    private readonly HashSet<string> _usedNames = new(StringComparer.OrdinalIgnoreCase);
    private readonly HashSet<string> _usedSsns = [];
    private readonly HashSet<string> _usedBondNumbers = [];
    private int _nextLicenseId = 1, _nextPermitId = 1, _nextBondId = 1;

    public List<LicenseRow> Licenses { get; } = [];
    public List<PermitRow> Permits { get; } = [];
    public List<EventRow> Events { get; } = [];
    public List<BondRow> Bonds { get; } = [];
    public List<AnnualReportRow> Reports { get; } = [];
    public List<BlastRow> Blasts { get; } = [];
    public List<ReceiptRow> Receipts { get; } = [];
    public List<ViolationRow> Violations { get; } = [];

    public Generator(int seed, DateOnly today, DemoUsers users, IReadOnlyList<County> counties, IPiiProtector pii)
    {
        _rnd = new Random(seed);
        _today = today;
        _users = users;
        _counties = counties;
        _pii = pii;
    }

    // =================================================================================================================
    // Operators and licenses
    // =================================================================================================================

    private sealed class Operator
    {
        public int Index;
        public string Company = "";
        public string? First, Last, Ssn, FederalTaxId;
        public County Home = null!;
        public List<LicenseRow> Terms { get; } = [];

        /// <summary>The license term in force on a date: the latest one issued by then, else the earliest.</summary>
        public LicenseRow LicenseAt(DateOnly date) =>
            Terms.Where(t => t.IssuedDate is { } d && d <= date).OrderBy(t => t.IssuedDate).LastOrDefault()
            ?? Terms.Where(t => t.IssuedDate is not null).OrderBy(t => t.IssuedDate).First();

        public LicenseRow Current => Terms.Where(t => t.Status == "ISS").OrderBy(t => t.IssuedDate).Last();
    }

    private readonly List<Operator> _active = [];
    private readonly List<Operator> _expired = [];

    public void Build()
    {
        // Superseded license terms: whatever is left of the 500 rows after the current, expired and in-progress ones.
        var superseded = LicenseRows - NewLicenseApplications - PendingLicenseRenewals - ActiveOperators - ExpiredOperators;
        var activeHistory = Spread(ActiveOperators, (int)Math.Round(superseded * 0.78), 3);
        var expiredHistory = Spread(ExpiredOperators, superseded - activeHistory.Sum(), 2);
        var pendingRenewal = Pick(ActiveOperators, PendingLicenseRenewals);

        for (var i = 0; i < ActiveOperators; i++) _active.Add(BuildActiveOperator(activeHistory[i], pendingRenewal.Contains(i)));
        for (var i = 0; i < ExpiredOperators; i++) _expired.Add(BuildExpiredOperator(expiredHistory[i]));
        for (var i = 0; i < NewLicenseApplications; i++) BuildNewLicenseApplication();

        foreach (var op in _active) BuildActiveOperatorPermits(op, _rnd.Next(4, 13));
        foreach (var op in _expired) BuildExpiredOperatorPermits(op, _rnd.Next(3, 10));

        ExpireOverdueTerms();
        AddApplicationFees();
        AddPendingBonds();
        AssignLicenseNumbers();
        AssignPermitNumbers();
        BuildViolations();
        NumberReceipts();
    }

    private Operator NewOperator()
    {
        var op = new Operator { Index = _active.Count + _expired.Count + 1, Home = PickCounty() };
        if (_rnd.NextDouble() < 0.12)
        {
            // A sole proprietor: licensed in their own name, identified by SSN (synthetic, 999 prefix, never issued).
            op.First = Pick(FirstNames);
            op.Last = Pick(LastNames);
            op.Company = UniqueName($"{op.First} {Initial()}. {op.Last} ({op.Last} {Pick(SoleTrades)})");
            op.Ssn = NewSsn();
        }
        else
        {
            op.Company = UniqueName($"{Pick(Places)} {Pick(CompanySuffixes)}");
            op.FederalTaxId = $"52-{_rnd.Next(1000000, 9999999)}";
        }
        return op;
    }

    private Operator BuildActiveOperator(int history, bool pendingRenewal)
    {
        var op = NewOperator();
        var currentExpiration = pendingRenewal ? _today.AddDays(_rnd.Next(-30, 121)) : _today.AddDays(_rnd.Next(20, 1081));
        BuildLicenseChain(op, history + 1, currentExpiration);
        if (pendingRenewal) BuildLicenseRenewalInProgress(op);
        return op;
    }

    private Operator BuildExpiredOperator(int history)
    {
        var op = NewOperator();
        var finalExpiration = _today.AddDays(-_rnd.Next(90, 2401));
        BuildLicenseChain(op, history + 1, finalExpiration);
        var last = op.Terms[^1];
        var day = Min(finalExpiration.AddDays(_rnd.Next(1, 61)), _today.AddDays(-1));
        last.Status = "EXPIRED";
        last.ActualEnd = finalExpiration;
        AddEvent("LICENSE", last.Id, "ISS", "EXPIRED", "EXPIRE", "reviewer", "License term ended without a renewal.", day);
        Touch(last, "reviewer", day);
        return op;
    }

    /// <summary>A license and its renewals, each a three-year term, the last ending on <paramref name="lastExpiration"/>.
    /// Every term but the last is superseded by the next.</summary>
    private void BuildLicenseChain(Operator op, int terms, DateOnly lastExpiration)
    {
        var expirations = new DateOnly[terms];
        expirations[terms - 1] = lastExpiration;
        for (var j = terms - 2; j >= 0; j--) expirations[j] = expirations[j + 1].AddYears(-LicenseTermYears);

        LicenseRow? root = null, previous = null;
        for (var j = 0; j < terms; j++)
        {
            var issue = j == 0 ? expirations[0].AddYears(-LicenseTermYears) : expirations[j - 1].AddDays(_rnd.Next(-45, 11));
            var row = NewLicenseRow(op, j == 0 ? "NEW" : "RENEWAL", previous, root);
            var walk = Walk("LICENSE", row.Id, LicenseSteps, LicenseSteps.Length - 1, Ending.None, issue, approver: PickLicenseApprover());
            ApplyWalk(row, walk);
            row.Status = "ISS";
            row.IssuedDate = issue;
            row.Expiration = expirations[j];
            AddLicenseFee(row);
            if (previous is not null) SupersedeLicense(previous, row);
            root ??= row;
            previous = row;
        }
    }

    private void BuildLicenseRenewalInProgress(Operator op)
    {
        var current = op.Current;
        var row = NewLicenseRow(op, "RENEWAL", current, op.Terms[0]);
        var reach = _rnd.Next(0, 4);
        var ending = _rnd.NextDouble() < 0.2 ? Ending.Paused : Ending.None;
        var walk = Walk("LICENSE", row.Id, LicenseSteps, reach, ending, _today.AddDays(-_rnd.Next(1, 21)), PickLicenseApprover());
        ApplyWalk(row, walk);
        if (reach >= 3) row.Expiration = current.Expiration!.Value.AddYears(LicenseTermYears);
    }

    private void BuildNewLicenseApplication()
    {
        var op = NewOperator();
        var row = NewLicenseRow(op, "NEW", null, null);
        var draw = _rnd.NextDouble();
        var reach = draw < 0.25 ? 0 : draw < 0.6 ? 1 : draw < 0.85 ? 2 : 3;
        var ending = _rnd.NextDouble() < 0.2 ? Ending.Paused : Ending.None;
        ApplyWalk(row, Walk("LICENSE", row.Id, LicenseSteps, reach, ending, _today.AddDays(-_rnd.Next(1, 41)), PickLicenseApprover()));
    }

    private LicenseRow NewLicenseRow(Operator op, string type, LicenseRow? source, LicenseRow? root)
    {
        var row = new LicenseRow
        {
            Id = _nextLicenseId++, Company = op.Company, ControlNumber = 20000 + op.Index, FederalTaxId = op.FederalTaxId,
            ApplicationType = type, SourceId = source?.Id, RootId = root?.Id, OperatorIndex = op.Index,
        };
        if (op.Ssn is not null)
        {
            row.SsnCipher = _pii.Protect(op.Ssn);
            row.SsnLast4 = op.Ssn[^4..];
        }
        Licenses.Add(row);
        op.Terms.Add(row);
        return row;
    }

    private void ApplyWalk(LicenseRow row, WalkResult walk)
    {
        row.Status = walk.Status;
        row.IsPaused = walk.Paused;
        row.ApplicationDate = walk.Start.AddDays(-_rnd.Next(1, 21));
        row.CreatedBy = "reviewer";
        row.CreatedUtc = walk.FirstUtc;
        row.ModifiedBy = walk.LastActor;
        row.ModifiedUtc = walk.LastUtc;
        row.LastAction = walk.LastDay;
        // The SL number is given out at the ASGN step; numbers are assigned at the end, in date order.
        _licenseAssignDates[row.Id] = walk.StepDays.TryGetValue("ASGN", out var assigned) ? assigned : null;
    }

    private void SupersedeLicense(LicenseRow previous, LicenseRow next)
    {
        var start = previous.IssuedDate!.Value;
        previous.Status = "EXPIRED";
        previous.ReplacedById = next.Id;
        previous.ActualEnd = Max(start, Min(previous.Expiration!.Value, next.IssuedDate!.Value.AddDays(-1)));
        AddEvent("LICENSE", previous.Id, "ISS", "EXPIRED", "SUPERSEDE", next.ModifiedBy, "Renewal issued.", next.IssuedDate!.Value, afterUtc: next.ModifiedUtc);
        Touch(previous, next.ModifiedBy, next.IssuedDate!.Value);
    }

    private readonly Dictionary<int, DateOnly?> _licenseAssignDates = [];

    private void AssignLicenseNumbers()
    {
        // SL numbers in the order they were assigned; renewals keep their root's number.
        var number = 100;
        foreach (var row in Licenses.Where(l => l.ApplicationType == "NEW" && _licenseAssignDates[l.Id] is not null)
                                    .OrderBy(l => _licenseAssignDates[l.Id]).ThenBy(l => l.Id))
            row.Number = $"SL-{++number:0000}";
        foreach (var row in Licenses.Where(l => l.RootId is not null))
            row.Number = Licenses[row.RootId!.Value - 1].Number;
    }

    // =================================================================================================================
    // Permits
    // =================================================================================================================

    private sealed class Site
    {
        public string Name = "";
        public string Type = "SP";
        public County County = null!;
        public string Sic = "1442";
        public decimal Acreage;
        public decimal Latitude, Longitude;
        public string? Npdes;
        public decimal Wetland;
        public bool Reforestation;
        public decimal BondRate;
    }

    private enum Final { Active, PendingRenewal, PendingModification, PendingTransfer, StoppedRenewal, Expired, Terminated }

    private void BuildActiveOperatorPermits(Operator op, int rows)
    {
        while (rows > 0)
        {
            var go = op.Home.Fips is "24023" or "24001" && _rnd.NextDouble() < 0.25;   // oil and gas: Garrett and Allegany
            var draw = _rnd.NextDouble();
            if (draw < 0.27) { NewPermitInProgress(op, NewSite(op, go)); rows--; continue; }
            if (draw < 0.35) { NewPermitStopped(op, NewSite(op, go)); rows--; continue; }

            // An issued permit and, for surface mines, its renewals (k terms) and what happened to the last one.
            var final = PickFinal(go);
            var extra = final is Final.PendingRenewal or Final.PendingModification or Final.PendingTransfer or Final.StoppedRenewal ? 1 : 0;
            var k = go ? 1 : Weighted((1, 0.55), (2, 0.35), (3, 0.10));
            if (k + extra > rows) { k = Math.Max(1, rows - extra); if (k + extra > rows) { final = Final.Active; extra = 0; k = 1; } }
            IssuedChain(op, NewSite(op, go), k, final);
            rows -= k + extra;
        }
    }

    private void BuildExpiredOperatorPermits(Operator op, int rows)
    {
        // An expired licensee's permits all ended before (or soon after) the license did.
        var licenseEnd = op.Terms[^1].ActualEnd!.Value;
        for (var i = 0; i < rows; i++)
        {
            var site = NewSite(op, op.Home.Fips is "24023" or "24001" && _rnd.NextDouble() < 0.2);
            var expiration = Min(licenseEnd.AddDays(_rnd.Next(-900, 1)), _today.AddDays(-70));
            var term = IssuedTerm(op, site, "NEW", null, null, expiration.AddYears(-PermitTermYears), expiration);
            ExpireTerm(term, auto: _rnd.NextDouble() < 0.7);
        }
    }

    private Final PickFinal(bool go) => go
        ? Weighted((Final.Active, 0.60), (Final.Expired, 0.30), (Final.Terminated, 0.10))
        : Weighted((Final.Active, 0.40), (Final.PendingRenewal, 0.19), (Final.PendingModification, 0.04), (Final.PendingTransfer, 0.04),
                   (Final.StoppedRenewal, 0.07), (Final.Expired, 0.20), (Final.Terminated, 0.06));

    private void IssuedChain(Operator op, Site site, int k, Final final)
    {
        // Expiration of the last term, by what happens to it.
        var lastExpiration = final switch
        {
            Final.Active => _today.AddDays(_rnd.Next(30, 1801)),
            Final.PendingRenewal => _today.AddDays(_rnd.Next(-45, 151)),
            Final.PendingModification or Final.PendingTransfer => _today.AddDays(_rnd.Next(150, 1501)),
            Final.StoppedRenewal => _today.AddDays(_rnd.Next(-200, 251)),
            Final.Expired => _today.AddDays(-_rnd.Next(70, 1601)),
            _ => _today.AddDays(_rnd.Next(-600, 1501)),
        };

        // Links between terms: renewals (new five-year term), and now and then a modification (same end date).
        var links = new string[k];
        for (var j = 1; j < k; j++) links[j] = j < k - 1 && _rnd.NextDouble() < 0.12 ? "MODIFICATION" : "RENEWAL";
        var expirations = new DateOnly[k];
        expirations[k - 1] = lastExpiration;
        for (var j = k - 2; j >= 0; j--) expirations[j] = links[j + 1] == "RENEWAL" ? expirations[j + 1].AddYears(-PermitTermYears) : expirations[j + 1];

        PermitRow? root = null, previous = null;
        var issues = new DateOnly[k];
        for (var j = 0; j < k; j++)
        {
            issues[j] = j == 0 ? expirations[0].AddYears(-PermitTermYears)
                : links[j] == "RENEWAL" ? expirations[j - 1].AddDays(_rnd.Next(-75, 21))
                : issues[j - 1].AddDays(_rnd.Next(200, Math.Max(201, (expirations[j - 1].DayNumber - issues[j - 1].DayNumber) - 120)));
            if (issues[j] >= _today) issues[j] = _today.AddDays(-_rnd.Next(5, 30));
            var term = IssuedTerm(op, site, j == 0 ? "NEW" : links[j], previous, root, issues[j], expirations[j]);
            if (previous is not null) SupersedePermit(previous, term);
            root ??= term;
            previous = term;
        }

        var last = previous!;
        switch (final)
        {
            case Final.PendingRenewal:
                FollowUpInProgress(op, last, root!, "RENEWAL");
                break;
            case Final.PendingModification:
                FollowUpInProgress(op, last, root!, "MODIFICATION");
                break;
            case Final.PendingTransfer:
                FollowUpInProgress(PickOther(op), last, root!, "TRANSFER");
                break;
            case Final.StoppedRenewal:
                FollowUpStopped(op, last, root!);
                break;
            case Final.Expired:
                ExpireTerm(last, auto: _rnd.NextDouble() < 0.7);
                break;
            case Final.Terminated:
                var from = Max(last.Effective!.Value.AddDays(60), _today.AddDays(-1500));
                var to = Min(Min(last.Expiration!.Value, _today).AddDays(-1), _today.AddDays(-1));
                if (from < to) TerminateTerm(last, from.AddDays(_rnd.Next(0, to.DayNumber - from.DayNumber + 1)));
                else if (last.Expiration < _today.AddDays(-65)) ExpireTerm(last, auto: true);
                break;
        }
    }

    /// <summary>One permit term taken all the way through the workflow and issued on <paramref name="issue"/>.</summary>
    private PermitRow IssuedTerm(Operator op, Site site, string type, PermitRow? source, PermitRow? root, DateOnly issue, DateOnly expiration)
    {
        var row = NewPermitRow(op, site, type, source, root);
        var walk = Walk("PERMIT", row.Id, PermitSteps, PermitSteps.Length - 1, Ending.None, issue, PickPermitApprover());
        ApplyWalk(row, walk, op);
        row.Status = "ISS";
        row.IssuedDate = issue;
        row.Effective = issue;
        row.Expiration = expiration;
        row.Blasting = true;
        AddIssuedPermitRecords(row, site);
        return row;
    }

    private void NewPermitInProgress(Operator op, Site site)
    {
        var row = NewPermitRow(op, site, "NEW", null, null);
        var reach = Weighted((0, 0.22), (1, 0.30), (2, 0.18), (3, 0.18), (4, 0.12));
        var ending = _rnd.NextDouble() < 0.25 ? Ending.Paused : Ending.None;
        // Last activity: most moved this month, but a real queue has a tail of applications waiting months on the
        // applicant, paused ones most of all. Without the tail, every open application would date from this fiscal year.
        var idleDays = ending == Ending.Paused
            ? Weighted((1, 0.3), (2, 0.7)) == 1 ? _rnd.Next(1, 61) : _rnd.Next(61, 401)
            : Weighted((1, 0.6), (2, 0.3), (3, 0.1)) switch { 1 => _rnd.Next(1, 31), 2 => _rnd.Next(31, 181), _ => _rnd.Next(181, 401) };
        ApplyWalk(row, Walk("PERMIT", row.Id, PermitSteps, reach, ending, _today.AddDays(-idleDays), PickPermitApprover()), op);
        if (reach >= 3) row.Expiration = _today.AddYears(PermitTermYears).AddDays(_rnd.Next(30, 200));
    }

    private void NewPermitStopped(Operator op, Site site)
    {
        var row = NewPermitRow(op, site, "NEW", null, null);
        var reach = Weighted((0, 0.15), (1, 0.35), (2, 0.15), (3, 0.20), (4, 0.15));
        var ending = _rnd.NextDouble() < 0.45 ? Ending.Denied : Ending.Withdrawn;
        ApplyWalk(row, Walk("PERMIT", row.Id, PermitSteps, reach, ending, _today.AddDays(-_rnd.Next(10, 2500)), PickPermitApprover()), op);
    }

    /// <summary>A renewal, modification or transfer application for the current term, still in the workflow.</summary>
    private void FollowUpInProgress(Operator holder, PermitRow source, PermitRow root, string type)
    {
        var site = _sites[root.Id];
        var row = NewPermitRow(holder, site, type, source, root);
        row.TransferConsent = type == "TRANSFER";
        var reach = Weighted((0, 0.2), (1, 0.3), (2, 0.15), (3, 0.2), (4, 0.15));
        var ending = _rnd.NextDouble() < 0.25 ? Ending.Paused : Ending.None;
        ApplyWalk(row, Walk("PERMIT", row.Id, PermitSteps, reach, ending, _today.AddDays(-_rnd.Next(1, 25)), PickPermitApprover()), holder);
        if (type == "RENEWAL" && reach >= 3) row.Expiration = source.Expiration!.Value.AddYears(PermitTermYears);
    }

    /// <summary>A renewal that was withdrawn or denied. If the current term had already ended, it expires with it.</summary>
    private void FollowUpStopped(Operator op, PermitRow source, PermitRow root)
    {
        var row = NewPermitRow(op, _sites[root.Id], "RENEWAL", source, root);
        var reach = Weighted((0, 0.2), (1, 0.4), (2, 0.2), (3, 0.2));
        var ending = _rnd.NextDouble() < 0.4 ? Ending.Denied : Ending.Withdrawn;
        var stopDay = Max(source.Expiration!.Value.AddDays(-_rnd.Next(20, 120)), source.Effective!.Value.AddDays(200));
        stopDay = Min(stopDay, _today.AddDays(-_rnd.Next(3, 40)));
        var walk = Walk("PERMIT", row.Id, PermitSteps, reach, ending, stopDay, PickPermitApprover());
        ApplyWalk(row, walk, op);
        if (source.Expiration < walk.LastDay)
        {
            source.Status = "EXPIRED";
            source.ActualEnd = source.Expiration;
            AddEvent("PERMIT", source.Id, "ISS", "EXPIRED", "EXPIRE", walk.LastActor, "Renewal stopped after the permit term ended.", walk.LastDay,
                afterUtc: walk.LastUtc);
            Touch(source, walk.LastActor, walk.LastDay);
        }
    }

    /// <summary>What dbo.uspExpirePermitTerms does every night: an issued term more than 60 days past its end, with no
    /// renewal in progress, becomes Expired.</summary>
    /// <remarks>The job's rule, exactly: past its end, and either 60 days past its expiration date or with a renewal that
    /// was denied or withdrawn, and no renewal still in progress. Dated the night the job would first have caught it.</remarks>
    private void ExpireOverdueTerms()
    {
        var inProgress = new HashSet<string> { "SUB", "REV", "FYID", "SITE", "APPR" };
        var pendingRenewalOf = Permits.Where(p => p.ApplicationType == "RENEWAL" && inProgress.Contains(p.Status))
                                      .Select(p => p.SourceId!.Value).ToHashSet();
        var renewalStoppedOn = Permits.Where(p => p.ApplicationType == "RENEWAL" && p.Status is "DENIED" or "WITHDRAWN")
                                      .GroupBy(p => p.SourceId!.Value)
                                      .ToDictionary(g => g.Key, g => g.Min(p => LastEventDay("PERMIT", p.Id)));
        foreach (var term in Permits.Where(p => p.Status == "ISS" && p.ReplacedById is null && !pendingRenewalOf.Contains(p.Id)).ToList())
        {
            var end = term.ActualEnd ?? term.Expiration!.Value;
            if (end >= _today) continue;
            var byWaiting = term.Expiration!.Value.AddDays(60);                       // expirationDate <= today - 60
            DateOnly? byStoppedRenewal = renewalStoppedOn.TryGetValue(term.Id, out var stopped) ? stopped.AddDays(1) : null;
            var caught = byStoppedRenewal is { } s && s < byWaiting ? s : byWaiting;
            if (caught > _today) continue;
            ExpireTerm(term, auto: true, jobDay: Max(caught, end.AddDays(1)));
        }
    }

    private DateOnly LastEventDay(string entity, int id) => DateOnly.FromDateTime(TimeZoneInfo.ConvertTimeFromUtc(
        Events.Where(e => e.EntityType == entity && e.EntityId == id).Max(e => e.OccurredUtc), Eastern));

    /// <summary>The application fee comes in with every application, whatever happens to it later. Issued terms got theirs
    /// with their other records; this adds it to applications that are in progress, denied or withdrawn.</summary>
    private void AddApplicationFees()
    {
        var paidPermits = Receipts.Where(r => r.PermitId is not null).Select(r => r.PermitId!.Value).ToHashSet();
        foreach (var p in Permits.Where(p => !paidPermits.Contains(p.Id))) AddPermitFee(p);
        var paidLicenses = Receipts.Where(r => r.LicenseId is not null).Select(r => r.LicenseId!.Value).ToHashSet();
        foreach (var l in Licenses.Where(l => !paidLicenses.Contains(l.Id))) AddLicenseFee(l);
    }

    /// <summary>A bond is posted while the application waits for MDE approval; most applications at that step have one,
    /// still under review.</summary>
    private void AddPendingBonds()
    {
        foreach (var p in Permits.Where(p => p.Status == "APPR"))
        {
            if (_rnd.NextDouble() >= 0.65) continue;
            var reached = DateOnly.FromDateTime(TimeZoneInfo.ConvertTimeFromUtc(Events
                .Where(e => e.EntityType == "PERMIT" && e.EntityId == p.Id && e.Action == "STEP" && e.To == "APPR").Max(e => e.OccurredUtc), Eastern));
            var posted = Min(reached.AddDays(_rnd.Next(0, 21)), _today.AddDays(-1));
            var type = Weighted(("SB", 0.65), ("LC", 0.2), ("CD", 0.1), ("CH", 0.05));
            Bonds.Add(new BondRow
            {
                Id = _nextBondId++, Number = BondNumber(type), PermitId = p.Id, Type = type,
                Amount = p.Type == "GO" ? 25000m : Math.Max(5000m, Math.Round(p.Acreage * p.BondRate, 2)),
                IssuedBy = type switch { "SB" => Pick(Sureties), "LC" or "CD" => Pick(Banks), _ => "Certified check on deposit" },
                IssueDate = posted, Status = "PENDING", Decision = "UNDER REVIEW",
                CreatedUtc = At(posted), ModifiedUtc = At(posted),
            });
        }
    }

    private void SupersedePermit(PermitRow previous, PermitRow next)
    {
        var start = previous.Effective!.Value;
        previous.Status = "REPLACED";
        previous.ReplacedById = next.Id;
        previous.ActualEnd = next.ApplicationType == "MODIFICATION"
            ? next.IssuedDate
            : Max(start, Min(previous.Expiration!.Value, next.IssuedDate!.Value.AddDays(-1)));
        var comment = next.ApplicationType switch { "TRANSFER" => "Transfer approved.", "MODIFICATION" => "Modification approved.", _ => "Renewal issued." };
        AddEvent("PERMIT", previous.Id, "ISS", "REPLACED", "SUPERSEDE", next.ModifiedBy, comment, next.IssuedDate!.Value, afterUtc: next.ModifiedUtc);
        Touch(previous, next.ModifiedBy, next.IssuedDate!.Value);
    }

    private void ExpireTerm(PermitRow term, bool auto, DateOnly? jobDay = null)
    {
        var end = term.ActualEnd ?? term.Expiration!.Value;
        term.Status = "EXPIRED";
        term.ActualEnd = end;
        jobDay ??= end.AddDays(60);
        if (auto && jobDay <= _today)
        {
            // The nightly job (dbo.uspExpirePermitTerms) runs as the application's own login, with no user.
            AddEvent("PERMIT", term.Id, "ISS", "EXPIRED", "EXPIRE", null, "Permit term expired without a renewal in progress.", jobDay.Value);
            Touch(term, "smog_app", jobDay.Value);
        }
        else
        {
            var day = Min(end.AddDays(_rnd.Next(1, 60)), _today.AddDays(-1));
            AddEvent("PERMIT", term.Id, "ISS", "EXPIRED", "EXPIRE", "reviewer", null, day);
            Touch(term, "reviewer", day);
        }
    }

    private void TerminateTerm(PermitRow term, DateOnly day)
    {
        term.Status = "TERMINATED";
        term.ActualEnd = day;
        AddEvent("PERMIT", term.Id, "ISS", "TERMINATED", "TERMINATE", "mrichardson", null, day);
        Touch(term, "mrichardson", day);
    }

    private readonly Dictionary<int, Site> _sites = [];

    private PermitRow NewPermitRow(Operator op, Site site, string type, PermitRow? source, PermitRow? root)
    {
        var row = new PermitRow
        {
            Id = _nextPermitId++, CommonName = site.Name, Type = site.Type, CountyId = site.County.Id, ApplicationType = type,
            SourceId = source?.Id, RootId = root?.Id, ReviewerId = _users.Id("reviewer"), Acreage = site.Acreage, Npdes = site.Npdes,
            Sic = site.Sic, Latitude = site.Latitude, Longitude = site.Longitude, WetlandAcres = site.Wetland,
            Reforestation = site.Reforestation, BondRate = site.BondRate, FederalTaxId = op.FederalTaxId,
            Blasting = site.Type == "SP" && _rnd.NextDouble() < 0.45, OperatorIndex = op.Index,
        };
        if (op.Ssn is not null)
        {
            row.OwnerFirst = op.First;
            row.OwnerLast = op.Last;
            row.OwnerSsnCipher = _pii.Protect(op.Ssn);
            row.OwnerSsnLast4 = op.Ssn[^4..];
        }
        Permits.Add(row);
        _sites[row.Id] = site;
        return row;
    }

    private void ApplyWalk(PermitRow row, WalkResult walk, Operator holder)
    {
        row.Status = walk.Status;
        row.IsPaused = walk.Paused;
        // The application usually arrives days or weeks before anyone enters it.
        row.ReceivedDate = walk.Start.AddDays(-_rnd.Next(1, 21));
        row.LicenseId = holder.LicenseAt(row.ReceivedDate).Id;
        row.CreatedBy = "reviewer";
        row.CreatedUtc = walk.FirstUtc;
        row.ModifiedBy = walk.LastActor;
        row.ModifiedUtc = walk.LastUtc;
        if (walk.StepDays.TryGetValue("FYID", out var fyid)) row.FyidDate = fyid;
    }

    private void AssignPermitNumbers()
    {
        // <fiscal year>-<SP|GO>-<nnnn>, numbered in the order numbers were generated within each fiscal year and type
        // (Maryland's fiscal year starts 1 July). Renewals, transfers and modifications keep the original number.
        foreach (var group in Permits.Where(p => p.ApplicationType == "NEW" && p.FyidDate is not null)
                                     .GroupBy(p => (Fy: FiscalYear(p.FyidDate!.Value) % 100, p.Type)))
        {
            var n = 0;
            foreach (var p in group.OrderBy(p => p.FyidDate).ThenBy(p => p.Id)) p.Number = $"{group.Key.Fy:00}-{group.Key.Type}-{++n:0000}";
        }
        foreach (var p in Permits.Where(p => p.RootId is not null)) p.Number = Permits[p.RootId!.Value - 1].Number;
    }

    private Site NewSite(Operator op, bool go)
    {
        // Most sites are in the operator's home county; some in neighbouring ones.
        var county = go ? op.Home : (_rnd.NextDouble() < 0.75 ? op.Home : PickCounty());
        var (lat, lon) = Centroids.TryGetValue(county.Fips, out var c) ? c : (39.0, -76.8);
        var place = Pick(Places);
        var site = new Site
        {
            Type = go ? "GO" : "SP", County = county,
            Latitude = Math.Round((decimal)(lat + (_rnd.NextDouble() - 0.5) * 0.24), 6),
            Longitude = Math.Round((decimal)(lon + (_rnd.NextDouble() - 0.5) * 0.30), 6),
            BondRate = Weighted((1250m, 0.7), (1500m, 0.2), (2500m, 0.1)),
        };
        if (go)
        {
            site.Name = UniqueName($"{place} Unit {_rnd.Next(1, 9)}H Well Pad");
            site.Sic = "1311";
            site.Acreage = Math.Round((decimal)(3 + _rnd.NextDouble() * 9), 2);
        }
        else
        {
            var (kind, sic) = Commodity(county.Fips);
            site.Name = UniqueName($"{place} {kind}");
            site.Sic = sic;
            site.Acreage = Math.Round((decimal)(5 + Math.Pow(_rnd.NextDouble(), 2) * 395), 2);
            site.Npdes = _rnd.NextDouble() < 0.75 ? $"MDG49{_rnd.Next(1000, 9999)}" : null;
            site.Wetland = _rnd.NextDouble() < 0.15 ? Math.Round((decimal)(0.1 + _rnd.NextDouble() * 3), 2) : 0;
            site.Reforestation = _rnd.NextDouble() < 0.3;
        }
        return site;
    }

    // =================================================================================================================
    // Bonds, annual reports, fees, blasts, notices of violation
    // =================================================================================================================

    private void AddIssuedPermitRecords(PermitRow term, Site site)
    {
        AddPermitFee(term);

        // Bond: posted a few weeks before issuance.
        var type = Weighted(("SB", 0.65), ("LC", 0.2), ("CD", 0.1), ("CH", 0.05));
        var amount = term.Type == "GO" ? 25000m : Math.Max(5000m, Math.Round(term.Acreage * site.BondRate, 2));
        Bonds.Add(new BondRow
        {
            Id = _nextBondId++, Number = BondNumber(type), PermitId = term.Id, Amount = amount, Type = type,
            IssuedBy = type switch { "SB" => Pick(Sureties), "LC" or "CD" => Pick(Banks), _ => "Certified check on deposit" },
            IssueDate = term.IssuedDate!.Value.AddDays(-_rnd.Next(7, 31)),
            CreatedUtc = At(term.IssuedDate!.Value.AddDays(-_rnd.Next(5, 7))), ModifiedUtc = At(term.IssuedDate!.Value),
        });

        // Blast records: one to five, while the term is in effect.
        var end = Min(term.Expiration!.Value, _today.AddDays(-1));
        var start = term.IssuedDate!.Value;
        if (end > start)
            for (var i = _rnd.Next(1, 6); i > 0; i--)
            {
                var day = start.AddDays(_rnd.Next(0, end.DayNumber - start.DayNumber + 1));
                Blasts.Add(new BlastRow
                {
                    PermitId = term.Id, LocalDateTime = day.ToDateTime(new TimeOnly(_rnd.Next(10, 16), _rnd.Next(0, 4) * 15)),
                    Ppv1 = Ppv(), Ppv2 = Ppv(), Ppv3 = Ppv(), PeakSound = Math.Round((decimal)(104 + _rnd.NextDouble() * 24), 1),
                    Location = $"{Pick(Faces)}, bench {_rnd.Next(1, 5)}",
                });
            }
    }

    /// <summary>Settles everything that depends on how each term finally ended: bond release, annual reports.</summary>
    private void FinishIssuedTerms()
    {
        foreach (var term in Permits.Where(p => p.WasIssued))
        {
            var ended = term.Status is "EXPIRED" or "TERMINATED" or "REPLACED";
            var endDay = term.ActualEnd ?? term.Expiration!.Value;
            var bond = Bonds.First(b => b.PermitId == term.Id);
            if (term.Status == "REPLACED" || (ended && _rnd.NextDouble() < 0.7))
            {
                // Released once the successor's bond is in place, or reclamation is accepted.
                bond.Status = "RELEASED";
                bond.ModifiedUtc = At(Min(endDay.AddDays(_rnd.Next(1, 120)), _today));
            }
            else if (!ended && _rnd.NextDouble() < 0.04)
                bond.ReplacementDue = _today.AddDays(_rnd.Next(5, 90));

            // Annual reports: one for each calendar year the term was in effect at year end, reported early the next year.
            var site = _sites[term.RootId ?? term.Id];
            var disturbed = 0m;
            for (var year = term.Effective!.Value.Year; year <= _today.Year - 1; year++)
            {
                var yearEnd = new DateOnly(year, 12, 31);
                if (yearEnd < term.Effective || yearEnd > endDay) continue;
                var received = new DateOnly(year + 1, _rnd.Next(1, 4), _rnd.Next(1, 29));
                if (received > _today) received = _today.AddDays(-_rnd.Next(1, 10));
                var report = new AnnualReportRow { PermitId = term.Id, Year = (short)year, ReceivedDate = received };
                if (term.Type == "SP")
                {
                    disturbed = Math.Min(term.Acreage, disturbed + Math.Round(term.Acreage * (decimal)(0.05 + _rnd.NextDouble() * 0.15), 2));
                    var tons = Math.Round(term.Acreage * (decimal)(800 + _rnd.NextDouble() * 5200), 0);
                    report.TonsMined = tons;
                    report.MineralValue = Math.Round(tons * (decimal)(9 + _rnd.NextDouble() * 7), 2);
                    report.AcresDisturbed = disturbed;
                    report.AcresReclaimed = Math.Round(disturbed * (decimal)(_rnd.NextDouble() * 0.6), 2);
                }
                else
                {
                    report.MineralValue = Math.Round((decimal)(200000 + _rnd.NextDouble() * 1800000), 2);
                    report.AcresDisturbed = Math.Round(site.Acreage * 0.6m, 2);
                    report.AcresReclaimed = 0;
                }
                report.Status = year == _today.Year - 1 && _rnd.NextDouble() < 0.25 ? "RECEIVED" : "COMPLETE";
                Reports.Add(report);
            }
        }
    }

    /// <summary>The application fee, paid with the application.</summary>
    private void AddPermitFee(PermitRow term) => Receipts.Add(new ReceiptRow
    {
        Type = "PERMIT_APP", ReceivedDate = term.ReceivedDate, PermitId = term.Id,
        Amount = term.Type == "GO" ? 2500m : term.ApplicationType switch { "NEW" => 750m, "RENEWAL" => 500m, _ => 250m },
        Notes = term.ApplicationType == "NEW" ? "Permit application fee." : $"Permit {term.ApplicationType.ToLowerInvariant()} application fee.",
    });

    private void AddLicenseFee(LicenseRow term) => Receipts.Add(new ReceiptRow
    {
        Type = "LICENSE_FEE", Amount = 400m, ReceivedDate = term.ApplicationDate, LicenseId = term.Id,
        Notes = term.ApplicationType == "NEW" ? "Operator license fee." : "Operator license renewal fee.",
    });

    private void BuildViolations()
    {
        FinishIssuedTerms();

        // About 15% of all permit records, issued or not, get one to three notices.
        var chosen = Pick(Permits.Count, (int)Math.Round(Permits.Count * 0.15));
        foreach (var index in chosen.Order())
        {
            var p = Permits[index];
            var count = _rnd.Next(1, 4);
            var from = p.Effective ?? p.ReceivedDate;
            var to = p.Status is "ISS" ? _today.AddDays(-1) : (p.ActualEnd ?? DateOnly.FromDateTime(p.ModifiedUtc)).AddDays(p.WasIssued ? 0 : 30);
            if (p.WasIssued && p.Status == "EXPIRED" && _rnd.NextDouble() < 0.2) to = Min(to.AddDays(400), _today.AddDays(-1));  // still operating
            to = Min(to, _today.AddDays(-1));
            if (to <= from) to = Min(from.AddDays(30), _today.AddDays(-1));
            if (to <= from) continue;
            for (var i = 0; i < count; i++)
            {
                var issued = from.AddDays(_rnd.Next(0, to.DayNumber - from.DayNumber + 1));
                var reason = !p.WasIssued ? "Site work began before the permit was issued."
                    : p.ActualEnd is { } e && issued > e ? "Mining continued after the permit term ended."
                    : Pick(ViolationReasons);
                var resolved = issued.AddDays(45) < _today && _rnd.NextDouble() < 0.8 ? issued.AddDays(_rnd.Next(10, 61)) : (DateOnly?)null;
                if (resolved > _today) resolved = null;
                Violations.Add(new ViolationRow
                {
                    PermitId = p.Id, Reason = reason, IssuedDate = issued, DueDate = issued.AddDays(30), ResolvedDate = resolved,
                    Status = resolved is null ? "INVESTIGATED" : "RESOLVED", Penalty = _rnd.Next(1, 41) * 250m,
                });
            }
        }
        foreach (var group in Violations.GroupBy(v => v.IssuedDate.Year % 100))
        {
            var n = 0;
            foreach (var v in group.OrderBy(v => v.IssuedDate).ThenBy(v => v.PermitId)) v.Number = $"NV-MP-{group.Key:00}-{++n:000}";
        }
    }

    private void NumberReceipts()
    {
        foreach (var group in Receipts.GroupBy(r => r.ReceivedDate.Year))
        {
            var n = 0;
            foreach (var r in group.OrderBy(r => r.ReceivedDate).ThenBy(r => r.LicenseId ?? 0).ThenBy(r => r.PermitId ?? 0))
                r.Number = $"RCPT-{group.Key}-{++n:0000}";
        }
    }

    // =================================================================================================================
    // Workflow history
    // =================================================================================================================

    private sealed record Step(string Code, int MinGap, int MaxGap, string Comment);

    private static readonly Step[] PermitSteps =
    [
        new("SUB", 0, 0, "Permit application entered."),
        new("REV", 5, 30, "Application package reviewed."),
        new("FYID", 3, 20, "Fiscal-year permit number assigned."),
        new("SITE", 10, 60, "Site map and reclamation plan reviewed."),
        new("APPR", 10, 45, "Application forwarded for MDE approval."),
        new("ISS", 7, 40, "Permit issued."),
    ];

    private static readonly Step[] LicenseSteps =
    [
        new("SUB", 0, 0, "License application entered."),
        new("REV", 3, 20, "Operator documents reviewed."),
        new("ASGN", 3, 15, "Operator license number assigned."),
        new("DEC", 5, 25, "Application forwarded for MDE decision."),
        new("ISS", 3, 20, "Operator license issued."),
    ];

    private enum Ending { None, Paused, Denied, Withdrawn }

    private sealed record WalkResult(string Status, bool Paused, DateOnly Start, DateOnly LastDay, DateTime FirstUtc, DateTime LastUtc,
        string LastActor, Dictionary<string, DateOnly> StepDays);

    /// <summary>
    /// The history of one application: entered (SUB), then each step up to <paramref name="reach"/>, with pauses now and
    /// then (paused and restarted, with a reason), and optionally a pause still open, a denial or a withdrawal at the end.
    /// The last event falls on <paramref name="lastDay"/>; everything else is placed before it.
    /// </summary>
    private WalkResult Walk(string entity, int id, Step[] steps, int reach, Ending ending, DateOnly lastDay, string approver)
    {
        var items = new List<(int Day, string? From, string To, string Action, string Actor, string? Comment)>
        {
            (0, null, steps[0].Code, "STEP", "reviewer", steps[0].Comment),
        };
        var day = 0;
        var current = steps[0].Code;
        for (var i = 1; i <= reach; i++)
        {
            var gap = _rnd.Next(steps[i].MinGap, steps[i].MaxGap + 1);
            if (_rnd.NextDouble() < 0.16 && gap >= 3)
            {
                var before = _rnd.Next(1, gap);
                var paused = _rnd.Next(10, 91);
                items.Add((day + before, current, current, "PAUSE", "reviewer", Pick(PauseReasons)));
                items.Add((day + before + paused, current, current, "RESTART", "reviewer", null));
                day += before + paused + Math.Max(1, gap - before);
            }
            else day += gap;
            var actor = steps[i].Code == "ISS" ? approver : "reviewer";
            items.Add((day, current, steps[i].Code, "STEP", actor, steps[i].Comment));
            current = steps[i].Code;
        }
        switch (ending)
        {
            case Ending.Paused:
                day += _rnd.Next(2, 21);
                items.Add((day, current, current, "PAUSE", "reviewer", Pick(PauseReasons)));
                break;
            case Ending.Denied:
                day += _rnd.Next(5, 41);
                items.Add((day, current, "DENIED", "STOP", entity == "PERMIT" ? "supervisor" : "rstreett", Pick(DenialReasons)));
                break;
            case Ending.Withdrawn:
                day += _rnd.Next(5, 41);
                items.Add((day, current, "WITHDRAWN", "STOP", "reviewer", null));
                break;
        }

        // Anchor: the last event lands on lastDay.
        var shift = lastDay.DayNumber - day;
        var stepDays = new Dictionary<string, DateOnly>();
        DateTime first = default, last = default;
        foreach (var item in items)
        {
            var d = DateOnly.FromDayNumber(item.Day + shift);
            var utc = At(d);
            if (item.Action == "STEP") stepDays[item.To] = d;
            AddEvent(entity, id, item.From, item.To, item.Action, item.Actor, item.Comment, d, exactUtc: utc);
            if (first == default) first = utc;
            last = utc;
        }
        var final = items[^1];
        var status = final.Action == "STOP" ? final.To : current;
        return new WalkResult(status, ending == Ending.Paused, DateOnly.FromDayNumber(shift), lastDay, first, last, final.Actor, stepDays);
    }

    private void AddEvent(string entity, int id, string? from, string to, string action, string? actor, string? comment, DateOnly day,
        DateTime? exactUtc = null, DateTime? afterUtc = null)
    {
        var utc = exactUtc ?? (afterUtc is { } after && DateOnly.FromDateTime(ToEastern(after)) == day ? after.AddMinutes(1) : At(day));
        Events.Add(new EventRow
        {
            EntityType = entity, EntityId = id, From = from, To = to, Action = action, Comment = comment, OccurredUtc = utc,
            ActorId = actor is null ? null : _users.Id(actor), ActorName = actor ?? "smog_app",
        });
    }

    private void Touch(LicenseRow row, string actor, DateOnly day)
    {
        row.ModifiedBy = actor;
        row.ModifiedUtc = Events.Where(e => e.EntityType == "LICENSE" && e.EntityId == row.Id).Max(e => e.OccurredUtc);
        row.LastAction = day;
    }

    private void Touch(PermitRow row, string actor, DateOnly day)
    {
        row.ModifiedBy = actor;
        row.ModifiedUtc = Events.Where(e => e.EntityType == "PERMIT" && e.EntityId == row.Id).Max(e => e.OccurredUtc);
    }

    // =================================================================================================================
    // Helpers
    // =================================================================================================================

    /// <summary>A moment during business hours (8:30 to 16:30 Eastern) on the day, in UTC.</summary>
    private DateTime At(DateOnly day)
    {
        var utc = TimeZoneInfo.ConvertTimeToUtc(day.ToDateTime(new TimeOnly(8, 30)).AddMinutes(_rnd.Next(0, 480)), Eastern);
        return utc < DateTime.UtcNow ? utc : DateTime.UtcNow.AddMinutes(-_rnd.Next(5, 60));   // never in the future
    }

    private static DateTime ToEastern(DateTime utc) => TimeZoneInfo.ConvertTimeFromUtc(DateTime.SpecifyKind(utc, DateTimeKind.Utc), Eastern);

    private static int FiscalYear(DateOnly d) => d.Month >= 7 ? d.Year + 1 : d.Year;

    private static DateOnly Min(DateOnly a, DateOnly b) => a < b ? a : b;
    private static DateOnly Max(DateOnly a, DateOnly b) => a > b ? a : b;

    private string PickPermitApprover() => Weighted(("supervisor", 0.5), ("mrichardson", 0.3), ("rstreett", 0.2));
    private string PickLicenseApprover() => Weighted(("rstreett", 0.5), ("mrichardson", 0.5));

    private Operator PickOther(Operator op)
    {
        Operator other;
        do other = _active[_rnd.Next(_active.Count)]; while (other == op);
        return other;
    }

    private County PickCounty()
    {
        var total = CountyWeights.Values.Sum();
        var draw = _rnd.NextDouble() * total;
        foreach (var (fips, weight) in CountyWeights)
        {
            draw -= weight;
            if (draw <= 0) return _counties.First(c => c.Fips == fips);
        }
        return _counties.First(c => c.Fips == "24023");
    }

    private (string Kind, string Sic) Commodity(string fips) => fips switch
    {
        "24023" or "24001" or "24043" or "24021" => Weighted((("Limestone Quarry", "1422"), 0.5), (("Sandstone Quarry", "1429"), 0.2),
                                                          (("Clay Pit", "1459"), 0.1), (("Sand and Gravel Pit", "1442"), 0.2)),
        "24013" or "24005" or "24025" or "24015" or "24027" or "24031" => Weighted((("Stone Quarry", "1423"), 0.45),
                                                          (("Sand and Gravel Pit", "1442"), 0.45), (("Borrow Pit", "1499"), 0.1)),
        _ => Weighted((("Sand and Gravel Pit", "1442"), 0.65), (("Clay Pit", "1459"), 0.15), (("Borrow Pit", "1499"), 0.2)),
    };

    private decimal Ppv() => Math.Round((decimal)(0.05 + Math.Pow(_rnd.NextDouble(), 1.6) * 0.85), 3);

    private string BondNumber(string type)
    {
        string number;
        do number = type switch
        {
            "SB" => $"SB-{_rnd.Next(1000000, 9999999)}",
            "LC" => $"LOC-{_rnd.Next(100000, 999999)}",
            "CD" => $"CD-{_rnd.Next(100000, 999999)}",
            _ => $"CK-{_rnd.Next(10000, 99999)}",
        };
        while (!_usedBondNumbers.Add(number));
        return number;
    }

    private string NewSsn()
    {
        string ssn;
        do ssn = $"999{_rnd.Next(10, 100)}{_rnd.Next(1000, 10000)}"; while (!_usedSsns.Add(ssn));
        return ssn;
    }

    private string UniqueName(string name)
    {
        if (_usedNames.Add(name)) return name;
        for (var n = 2; ; n++) if (_usedNames.Add($"{name} No. {n}")) return $"{name} No. {n}";
    }

    private char Initial() => (char)('A' + _rnd.Next(0, 26));

    private T Pick<T>(IReadOnlyList<T> list) => list[_rnd.Next(list.Count)];

    private HashSet<int> Pick(int count, int take) => [.. Enumerable.Range(0, count).OrderBy(_ => _rnd.Next()).Take(take)];

    /// <summary>Spreads <paramref name="total"/> among <paramref name="count"/> slots, at most <paramref name="max"/> each.</summary>
    private int[] Spread(int count, int total, int max)
    {
        var slots = new int[count];
        for (var placed = 0; placed < total;)
        {
            var i = _rnd.Next(count);
            if (slots[i] < max) { slots[i]++; placed++; }
        }
        return slots;
    }

    private T Weighted<T>(params (T Value, double Weight)[] options)
    {
        var draw = _rnd.NextDouble() * options.Sum(o => o.Weight);
        foreach (var (value, weight) in options)
        {
            draw -= weight;
            if (draw <= 0) return value;
        }
        return options[^1].Value;
    }

    private static TimeZoneInfo FindEastern()
    {
        try { return TimeZoneInfo.FindSystemTimeZoneById("America/New_York"); }
        catch (TimeZoneNotFoundException) { return TimeZoneInfo.FindSystemTimeZoneById("Eastern Standard Time"); }
    }

    // ---- Word lists ---------------------------------------------------------------------------------------------------

    private static readonly Dictionary<string, double> CountyWeights = new()
    {
        ["24023"] = 10, ["24001"] = 10, ["24043"] = 8, ["24021"] = 8, ["24013"] = 6, ["24005"] = 6, ["24025"] = 5, ["24015"] = 5,
        ["24027"] = 3, ["24031"] = 3, ["24033"] = 7, ["24003"] = 6, ["24017"] = 6, ["24037"] = 4, ["24009"] = 3, ["24035"] = 4,
        ["24029"] = 3, ["24011"] = 4, ["24041"] = 3, ["24019"] = 3, ["24045"] = 5, ["24047"] = 4, ["24039"] = 2,
    };

    private static readonly Dictionary<string, (double Lat, double Lon)> Centroids = new()
    {
        ["24023"] = (39.53, -79.27), ["24001"] = (39.62, -78.70), ["24043"] = (39.60, -77.81), ["24021"] = (39.47, -77.40),
        ["24013"] = (39.56, -77.02), ["24005"] = (39.46, -76.63), ["24025"] = (39.54, -76.30), ["24015"] = (39.57, -75.95),
        ["24027"] = (39.25, -76.93), ["24031"] = (39.14, -77.20), ["24033"] = (38.83, -76.85), ["24003"] = (38.99, -76.56),
        ["24017"] = (38.51, -77.02), ["24037"] = (38.28, -76.61), ["24009"] = (38.54, -76.57), ["24035"] = (39.04, -76.08),
        ["24029"] = (39.24, -76.10), ["24011"] = (38.87, -75.83), ["24041"] = (38.77, -76.08), ["24019"] = (38.45, -76.03),
        ["24045"] = (38.37, -75.63), ["24047"] = (38.22, -75.33), ["24039"] = (38.07, -75.85),
    };

    private static readonly string[] Places =
    [
        "Bear Run", "Piney Ridge", "Laurel Fork", "Rocky Gap", "Catoctin Valley", "Monocacy Creek", "Antietam Ridge", "Conococheague",
        "Patapsco Bend", "Powder Mill", "Liberty Hills", "Piney Run", "Little Patuxent", "Cabin Branch", "Oak Grove", "Piscataway Creek",
        "Chesapeake Terrace", "Port Tobacco", "Elk River", "Deer Creek", "Savage River", "Casselman", "Georges Creek", "Town Creek",
        "Sideling Hill", "Licking Creek", "Beaver Creek", "Tuscarora", "Linganore", "Bush Creek", "Sams Creek", "Big Pipe Creek",
        "Gunpowder Falls", "Loch Raven", "Bynum Run", "Winters Run", "Octoraro", "Northeast River", "Big Elk", "Cat Tail Branch",
        "Hawlings River", "Seneca Creek", "Mattawoman", "Zekiah Swamp", "Nanjemoy", "St. Clements", "Breton Bay", "Hunting Creek",
        "Parker Creek", "Severn Run", "Magothy", "Wye River", "Corsica", "Chester River", "Tuckahoe", "Choptank", "Marshyhope",
        "Transquaking", "Nanticoke", "Wicomico Ridge", "Pocomoke", "Dividing Creek", "Manokin", "Sinepuxent", "Assawoman",
        "Fifteenmile Creek", "Evitts Creek", "Wills Mountain", "Dans Mountain", "Backbone Mountain", "Meadow Mountain", "Negro Mountain",
        "Shade Run", "Cherry Run", "Fair View", "Clear Spring", "Pleasant Valley", "Middle Creek", "Owens Creek", "Glade Creek",
    ];

    private static readonly string[] CompanySuffixes =
    [
        "Aggregates LLC", "Sand and Gravel Company", "Quarry Partners", "Materials and Stone Inc.", "Excavation Services LLC",
        "Construction Materials", "Mineral Resources LLC", "Earthworks Company", "Stone and Supply Inc.", "Land and Aggregate Co.",
        "Energy LLC", "Paving and Materials Inc.", "Hauling and Grading LLC", "Industrial Minerals Corp.", "Rock Products Inc.",
    ];

    private static readonly string[] SoleTrades = ["Excavating", "Grading", "Hauling", "Sand and Gravel", "Stone", "Land Clearing"];

    private static readonly string[] FirstNames =
    [
        "James", "Robert", "John", "Michael", "David", "William", "Richard", "Joseph", "Thomas", "Charles", "Mary", "Patricia", "Linda",
        "Barbara", "Elizabeth", "Jennifer", "Maria", "Susan", "Margaret", "Dorothy", "Daniel", "Mark", "Donald", "Steven", "Paul",
    ];

    private static readonly string[] LastNames =
    [
        "Miller", "Shaffer", "Brenneman", "Glotfelty", "Beitzel", "Kimmel", "Wolfe", "Fike", "Sines", "Riley", "Stanton", "Harman",
        "Lowdermilk", "Bittinger", "Durst", "Friend", "Custer", "Martz", "Broadwater", "Twigg", "Hott", "Shank", "Grove", "Baker",
    ];

    private static readonly string[] Sureties =
    [
        "Harbor State Surety Company", "Piedmont Fidelity Insurance", "Allegheny Casualty Company", "Old Line Surety Corp.",
        "Tidewater Bonding Company", "Blue Ridge Indemnity Inc.",
    ];

    private static readonly string[] Banks =
    [
        "Chesapeake Trust Bank", "First Mountain National Bank", "Eastern Shore Savings Bank", "Patapsco Valley Bank", "Western Maryland Bank",
    ];

    private static readonly string[] Faces = ["North pit face", "South pit face", "East highwall", "West highwall", "Main quarry floor", "Haul road cut"];

    private static readonly string[] PauseReasons =
    [
        "Waiting for the applicant's revised reclamation plan.", "Waiting for the stormwater (NPDES) authorization.",
        "Applicant asked for more time to answer review comments.", "Waiting for the county zoning letter.",
        "Waiting for the bond to be posted.", "Site inspection postponed by weather.", "Waiting for the wetland delineation.",
        "Waiting for the adjacent landowner notices.", "Waiting for the forest conservation plan.",
    ];

    private static readonly string[] DenialReasons =
    [
        "The reclamation plan does not meet the minimum standards.", "The applicant did not post the required bond.",
        "The site lies within a protected wetland buffer.", "The application was incomplete after two requests for information.",
        "The proposed mining depth would affect the public water supply.",
    ];

    private static readonly string[] ViolationReasons =
    [
        "Sediment barrier damaged along the downslope boundary.", "Unstabilized haul road caused sediment tracking onto a public road.",
        "Stormwater inspection records were incomplete.", "Required perimeter markers were missing near the reclamation area.",
        "Stockpile runoff reached an unapproved drainage channel.", "Mining disturbed land outside the permitted boundary.",
        "Blast vibration exceeded the permitted limit at the nearest dwelling.", "Annual report was not submitted on time.",
        "Topsoil stockpile was not stabilized within the required time.",
    ];
}
