namespace Smog.DemoSeed;

// In-memory rows, one class per table, with the ids the bulk load keeps. Field names follow the columns.

public sealed class LicenseRow
{
    public int Id;
    public string? Number;
    public string Company = "";
    public int? ControlNumber;
    public byte[]? SsnCipher;
    public string? SsnLast4;
    public string? FederalTaxId;
    public string Status = "SUB";
    public bool IsPaused;
    public string ApplicationType = "NEW";
    public int? SourceId, RootId, ReplacedById;
    public DateOnly? ActualEnd;
    public DateOnly ApplicationDate;
    public DateOnly? Expiration;
    public DateOnly? LastAction;
    public string CreatedBy = "reviewer";
    public DateTime CreatedUtc;
    public string ModifiedBy = "reviewer";
    public DateTime ModifiedUtc;

    // Not stored: the day the term was issued (it lives in the workflow history), and which operator holds it.
    public DateOnly? IssuedDate;
    public int OperatorIndex;
}

public sealed class PermitRow
{
    public int Id;
    public string? Number;
    public string CommonName = "";
    public string Type = "SP";
    public int? LicenseId;
    public int CountyId;
    public string Status = "SUB";
    public bool IsPaused;
    public string ApplicationType = "NEW";
    public int? SourceId, RootId, ReplacedById;
    public DateOnly? ActualEnd;
    public bool TransferConsent;
    public DateOnly ReceivedDate;
    public int? ReviewerId;
    public decimal Acreage;
    public string? Npdes;
    public string Sic = "1442";
    public DateOnly? Effective;
    public DateOnly? Expiration;
    public decimal Latitude, Longitude;
    public string? OwnerFirst, OwnerLast;
    public byte[]? OwnerSsnCipher;
    public string? OwnerSsnLast4;
    public string? FederalTaxId;
    public decimal WetlandAcres;
    public bool Blasting;
    public bool Reforestation;
    public decimal BondRate = 1250m;
    public string CreatedBy = "reviewer";
    public DateTime CreatedUtc;
    public string ModifiedBy = "reviewer";
    public DateTime ModifiedUtc;

    // Not stored.
    public DateOnly? FyidDate;
    public int OperatorIndex;
    public bool WasIssued => IssuedDate is not null;
    public DateOnly? IssuedDate;
}

public sealed class EventRow
{
    public string EntityType = "";
    public int EntityId;
    public string? From;
    public string To = "";
    public string Action = "STEP";
    public int? ActorId;
    public string ActorName = "";
    public string? Comment;
    public DateTime OccurredUtc;
}

public sealed class BondRow
{
    public int Id;
    public string Number = "";
    public int PermitId;
    public decimal Amount;
    public string IssuedBy = "";
    public string Type = "SB";
    public string ActionType = "BOND";
    public DateOnly IssueDate;
    public string Status = "ISSUED";
    public string Decision = "APPROVED";
    public DateOnly? ReplacementDue;
    public DateTime CreatedUtc, ModifiedUtc;
}

public sealed class AnnualReportRow
{
    public int PermitId;
    public short Year;
    public DateOnly ReceivedDate;
    public decimal? TonsMined;
    public decimal? MineralValue;
    public decimal? AcresDisturbed;
    public decimal? AcresReclaimed;
    public string Status = "COMPLETE";
}

public sealed class BlastRow
{
    public int PermitId;
    public DateTime LocalDateTime;
    public decimal Ppv1, Ppv2, Ppv3, PeakSound;
    public string Location = "";
}

public sealed class ReceiptRow
{
    public string Number = "";
    public string Type = "PERMIT_APP";
    public decimal Amount;
    public DateOnly ReceivedDate;
    public int? PermitId, LicenseId;
    public string Notes = "";
}

public sealed class ViolationRow
{
    public string Number = "";
    public int PermitId;
    public string Reason = "";
    public decimal Penalty;
    public string Status = "INVESTIGATED";
    public DateOnly IssuedDate;
    public DateOnly? DueDate, ResolvedDate;
}
