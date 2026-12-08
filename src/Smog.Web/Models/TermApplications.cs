using System.ComponentModel.DataAnnotations;
using Smog.Web.Infrastructure.Web;

namespace Smog.Web.Models;

public static class ApplicationTypes
{
    public static string Name(string code) => code switch
    {
        "RENEWAL" => "Renewal",
        "TRANSFER" => "Transfer",
        "MODIFICATION" => "Modification",
        _ => "New",
    };

    public static bool HasTurnaround(string code) => code is "NEW" or "RENEWAL";
}

public sealed class FollowUpForm : IValidatableObject
{
    public int? LicenseeId { get; set; }
    [Required(ErrorMessage = "Choose an existing permit or license.")]
    public int? SourceId { get; set; }
    [Required]
    [RegularExpression("^(RENEWAL|TRANSFER|MODIFICATION)$", ErrorMessage = "Choose an application type.")]
    public string ApplicationTypeCode { get; set; } = "RENEWAL";
    [Required(ErrorMessage = "Enter the application received date.")]
    public DateTime? ReceivedDate { get; set; }
    public DateTime? ProposedExpirationDate { get; set; }
    public int? DestinationLicenseId { get; set; }
    public bool TransferConsentConfirmed { get; set; }
    public Guid SubmissionKey { get; set; } = Guid.NewGuid();

    public IEnumerable<ValidationResult> Validate(ValidationContext validationContext)
    {
        var today = Fmt.ToEastern(DateTime.UtcNow).Date;
        if (ReceivedDate?.Date > today)
            yield return new ValidationResult("The application received date cannot be in the future.", [nameof(ReceivedDate)]);
        if (ApplicationTypeCode == "RENEWAL" && ProposedExpirationDate?.Date <= today)
            yield return new ValidationResult("The proposed expiration date must be in the future.", [nameof(ProposedExpirationDate)]);
        if (ApplicationTypeCode == "TRANSFER")
        {
            if (DestinationLicenseId is null || DestinationLicenseId == LicenseeId)
                yield return new ValidationResult("Choose a different receiving licensee.", [nameof(DestinationLicenseId)]);
            if (!TransferConsentConfirmed)
                yield return new ValidationResult("Confirm the current licensee agreed to the transfer.", [nameof(TransferConsentConfirmed)]);
        }
    }
}

public sealed class FollowUpLicensee
{
    public int LicenseId { get; set; }
    public string CompanyName { get; set; } = "";
    public string? LicenseNumber { get; set; }
    public bool IsActive { get; set; }
    public string Label => $"{CompanyName} ({LicenseNumber})";
}

public sealed class FollowUpPermit
{
    public int PermitId { get; set; }
    public string PermitNumber { get; set; } = "";
    public string CommonName { get; set; } = "";
    public DateTime? ExpirationDate { get; set; }
    public bool CanTransferOrModify { get; set; }
    public int? PendingApplicationId { get; set; }
    public string Label => $"{CommonName} ({PermitNumber})";
}

public sealed record PermitFollowUpModel(FollowUpForm Form, IReadOnlyList<FollowUpLicensee> Licensees,
    IReadOnlyList<FollowUpPermit> Permits);

public sealed record LicenseRenewalModel(FollowUpForm Form, LicenseDetail License);

public sealed class TermHistoryItem
{
    public int RecordId { get; set; }
    public string? RecordNumber { get; set; }
    public string RecordName { get; set; } = "";
    public string ApplicationTypeCode { get; set; } = "NEW";
    public string StatusName { get; set; } = "";
    public string? LicenseeName { get; set; }
    public decimal? Latitude { get; set; }
    public decimal? Longitude { get; set; }
    public DateTime? ReceivedDate { get; set; }
    public DateTime? StartDate { get; set; }
    public DateTime? ExpirationDate { get; set; }
    public DateTime? ActualEndDate { get; set; }
}

public sealed record TermHistoryModel(string ControllerName, string RecordName, string RecordNumber, int RecordId,
    IReadOnlyList<TermHistoryItem> Items);

public sealed class PermitTermForm
{
    [Required, RegularExpression("^(EXPIRE|TERMINATE|EXTEND)$", ErrorMessage = "Choose a permit term action.")]
    public string Action { get; set; } = "";
    public DateTime? ExtensionEndDate { get; set; }
}
