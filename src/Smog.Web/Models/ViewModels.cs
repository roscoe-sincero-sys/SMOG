using System.ComponentModel.DataAnnotations;
using System.Globalization;
using Microsoft.AspNetCore.Mvc.ModelBinding;

namespace Smog.Web.Models;

public sealed record RecentRecordCardsModel(string Module, IReadOnlyList<RecentRecord> Records);

public sealed class LoginViewModel
{
    [Required(ErrorMessage = "Enter your user name."), StringLength(100), Display(Name = "User name")]
    public string UserName { get; set; } = "";

    [Required(ErrorMessage = "Enter your password."), StringLength(128), DataType(DataType.Password), Display(Name = "Password")]
    public string Password { get; set; } = "";

    public string? ReturnUrl { get; set; }
}

public sealed class VerifyViewModel
{
    [Display(Name = "Sign-in code")]
    public string? Code { get; set; }
    public string? ReturnUrl { get; set; }
    public string MaskedEmail { get; set; } = "";
    public int CodeLength { get; set; } = 6;
    public int LifetimeMinutes { get; set; } = 5;
}

public sealed class ChangePasswordViewModel
{
    [Required(ErrorMessage = "Enter your current password."), DataType(DataType.Password), Display(Name = "Current password")]
    public string CurrentPassword { get; set; } = "";

    [Required(ErrorMessage = "Enter a new password."), DataType(DataType.Password), Display(Name = "New password")]
    public string NewPassword { get; set; } = "";

    [Required(ErrorMessage = "Enter the new password again."), DataType(DataType.Password), Display(Name = "Confirm new password")]
    public string ConfirmPassword { get; set; } = "";
}

public sealed class ForgotPasswordViewModel
{
    [Required(ErrorMessage = "Enter your user name."), StringLength(100)]
    public string UserName { get; set; } = "";
}

public sealed class ResetPasswordViewModel
{
    [Required(ErrorMessage = "Enter your reset code."), StringLength(12)]
    public string Code { get; set; } = "";

    [Required(ErrorMessage = "Enter a new password."), DataType(DataType.Password), Display(Name = "New password")]
    public string NewPassword { get; set; } = "";

    [Required(ErrorMessage = "Enter the new password again."), Compare(nameof(NewPassword), ErrorMessage = "The passwords do not match.")]
    [DataType(DataType.Password), Display(Name = "Confirm new password")]
    public string ConfirmPassword { get; set; } = "";
}

public sealed class DashboardViewModel
{
    public required DashboardSummary Summary { get; init; }
    public required IReadOnlyList<PermitQueueItem> PermitQueue { get; init; }
    public required IReadOnlyList<LicenseQueueItem> LicenseQueue { get; init; }
    public required IReadOnlyList<Alert> Alerts { get; init; }
}

public sealed class PermitDetailViewModel
{
    public required PermitDetail Permit { get; init; }
    public required IReadOnlyList<WorkflowStep> Steps { get; init; }
    public string ActiveTab { get; init; } = "general";
    public bool CanInsert { get; init; }
    public bool CanUpdate { get; init; }
    public bool CanDelete { get; init; }
    public bool CanApprove { get; init; }
    public bool CanRevealPii { get; init; }
    public IReadOnlyList<AnnualReport> AnnualReports { get; init; } = [];
    public IReadOnlyList<BlastRecord> BlastRecords { get; init; } = [];
    public IReadOnlyList<Bond> Bonds { get; init; } = [];
    public IReadOnlyList<Violation> Violations { get; init; } = [];
    public IReadOnlyList<WorkflowEvent> History { get; init; } = [];
    public required WorkflowTiming Timing { get; init; }

    public WorkflowStep? NextStep => WorkflowTiming.IsComplete(Permit.StatusCode) ? null
        : Steps.Where(s => s.SortOrder > Permit.StatusSortOrder).MinBy(s => s.SortOrder);
    public int CurrentStepOrder => Steps.FirstOrDefault(s => s.StatusCode ==
        (WorkflowTiming.IsIssuedTerm(Permit.StatusCode) ? "ISS" : Timing.Stop?.FromStatusCode))?.SortOrder
        ?? Permit.StatusSortOrder;

    public static readonly IReadOnlyList<(string Key, string Label)> Tabs =
    [
        ("general", "General Info"),
        ("owner", "Incorporation & PII"),
        ("reports", "Annual Reports"),
        ("blasting", "Blasting & Field Data"),
        ("bonds", "Bonds & Violations"),
        ("history", "Workflow History"),
    ];

    /// <summary>Label of the action button that moves the permit to <paramref name="next"/>.</summary>
    public static string ActionLabel(string nextCode) => nextCode switch
    {
        "REV" => "Start Staff Review",
        "FYID" => "Generate FY Permit Number",
        "SITE" => "Process Site Details",
        "APPR" => "Submit for MDE Approval",
        "ISS" => "Issue Permit",
        _ => "Advance",
    };
}

public sealed class LicenseDetailViewModel
{
    public required LicenseDetail License { get; init; }
    public required IReadOnlyList<WorkflowStep> Steps { get; init; }
    public required IReadOnlyList<LicensePermit> Permits { get; init; }
    public required IReadOnlyList<WorkflowEvent> History { get; init; }
    public required WorkflowTiming Timing { get; init; }
    public bool CanInsert { get; init; }
    public bool CanUpdate { get; init; }
    public bool CanDelete { get; init; }
    public bool CanApprove { get; init; }
    public bool CanRevealPii { get; init; }

    public WorkflowStep? NextStep => WorkflowTiming.IsComplete(License.StatusCode) ? null
        : Steps.Where(s => s.SortOrder > License.StatusSortOrder).MinBy(s => s.SortOrder);
    public int CurrentStepOrder => Steps.FirstOrDefault(s => s.StatusCode ==
        (WorkflowTiming.IsIssuedTerm(License.StatusCode) ? "ISS" : Timing.Stop?.FromStatusCode))?.SortOrder
        ?? License.StatusSortOrder;

    public static string ActionLabel(string nextCode) => nextCode switch
    {
        "REV" => "Start Staff Review",
        "ASGN" => "Assign License Number",
        "DEC" => "Confirm & Move to Decision",
        "ISS" => "Approve & Issue License",
        _ => "Advance",
    };
}

public sealed class StepperModel
{
    public required IReadOnlyList<WorkflowStep> Steps { get; init; }
    public int CurrentSortOrder { get; init; }
    public string Label { get; init; } = "Workflow progress";
}

public sealed class PermitEditModel : IValidatableObject
{
    public int? PermitId { get; set; }
    public bool IdentityLocked { get; set; }
    public string ApplicationTypeCode { get; set; } = "NEW";
    public DateTime? ActualEndDate { get; set; }

    /// <summary>Random per-form key: submitting the same new-record form twice creates one record.</summary>
    public Guid SubmissionKey { get; set; } = Guid.NewGuid();

    [Required(ErrorMessage = "Enter the common name."), StringLength(200), Display(Name = "Common name (site or permittee)")]
    public string CommonName { get; set; } = "";

    [Required, Display(Name = "Permit type")]
    public string PermitTypeCode { get; set; } = "SP";

    [Display(Name = "Operator license")]
    public int? LicenseId { get; set; }

    [Required(ErrorMessage = "Choose the county."), Display(Name = "County")]
    public int? CountyId { get; set; }

    [Display(Name = "Assigned reviewer")]
    public int? ReviewerAppUserId { get; set; }

    [Range(0, 99_999_999), Display(Name = "Permitted acreage")]
    public decimal? Acreage { get; set; }

    [StringLength(20), Display(Name = "NPDES number")]
    public string? NpdesNumber { get; set; }

    [StringLength(4), RegularExpression(@"^\d{4}$", ErrorMessage = "SIC code is four digits."), Display(Name = "SIC code")]
    public string? SicCode { get; set; }

    [DataType(DataType.Date), Display(Name = "Effective date")]
    public DateTime? EffectiveDate { get; set; }

    [DataType(DataType.Date), Display(Name = "Application received date")]
    public DateTime? ApplicationReceivedDate { get; set; }

    [DataType(DataType.Date), Display(Name = "Expiration date")]
    public DateTime? ExpirationDate { get; set; }

    [Range(37.8, 39.8, ErrorMessage = "Latitude must be within Maryland (37.8 to 39.8)."), Display(Name = "Latitude")]
    public decimal? Latitude { get; set; }

    [Range(-79.6, -75.0, ErrorMessage = "Longitude must be within Maryland (-79.6 to -75.0)."), Display(Name = "Longitude")]
    public decimal? Longitude { get; set; }

    [StringLength(100), Display(Name = "Owner first name")]
    public string? OwnerFirstName { get; set; }

    [StringLength(100), Display(Name = "Owner last name")]
    public string? OwnerLastName { get; set; }

    [Display(Name = "Owner Social Security number")]
    public string? OwnerSsn { get; set; }

    public string? OwnerSsnLast4 { get; set; }

    [StringLength(20), Display(Name = "Federal tax ID")]
    public string? FederalTaxId { get; set; }

    [Range(0, 99_999_999), Display(Name = "Wetland mitigation acres")]
    public decimal? WetlandAcres { get; set; }

    [Display(Name = "Blasting required")]
    public bool BlastingRequired { get; set; }

    [Display(Name = "Reforestation required")]
    public bool ReforestationRequired { get; set; }

    [Range(0, 1_000_000), Display(Name = "Bond rate per acre ($)")]
    public decimal BondRatePerAcre { get; set; } = 1250m;

    public IEnumerable<ValidationResult> Validate(ValidationContext validationContext)
    {
        if (PermitId is null && ApplicationReceivedDate is null)
            yield return new ValidationResult("Enter the application received date.", [nameof(ApplicationReceivedDate)]);
        if (ApplicationReceivedDate?.Date > Infrastructure.Web.Fmt.ToEastern(DateTime.UtcNow).Date)
            yield return new ValidationResult("The application received date cannot be in the future.", [nameof(ApplicationReceivedDate)]);
        if (!PermitTypes.All.ContainsKey(PermitTypeCode))
            yield return new ValidationResult("Choose a permit type.", [nameof(PermitTypeCode)]);
        if (EffectiveDate is not null && ExpirationDate is not null && ExpirationDate <= EffectiveDate
            && !(ActualEndDate > ExpirationDate && ActualEndDate >= EffectiveDate))
            yield return new ValidationResult("The expiration date must be after the effective date.", [nameof(ExpirationDate)]);
        if (!string.IsNullOrWhiteSpace(OwnerSsn) && Infrastructure.Security.Ssn.Normalize(OwnerSsn) is null)
            yield return new ValidationResult("Enter the SSN as nine digits, for example 123-45-6789.", [nameof(OwnerSsn)]);
    }
}

public sealed class LicenseEditModel : IValidatableObject
{
    public int? LicenseId { get; set; }

    /// <summary>Random per-form key: submitting the same new-record form twice creates one record.</summary>
    public Guid SubmissionKey { get; set; } = Guid.NewGuid();

    [Required(ErrorMessage = "Enter the company or operator name."), StringLength(200), Display(Name = "Company or operator name")]
    public string CompanyName { get; set; } = "";

    [Display(Name = "Control number")]
    public int? ControlNumber { get; set; }

    [Display(Name = "Licensee Social Security number")]
    public string? LicenseeSsn { get; set; }

    public string? LicenseeSsnLast4 { get; set; }

    [StringLength(20), Display(Name = "Federal employer ID")]
    public string? FederalTaxId { get; set; }

    [DataType(DataType.Date), Display(Name = "Application date")]
    public DateTime? ApplicationDate { get; set; }

    [DataType(DataType.Date), Display(Name = "Expiration date")]
    public DateTime? ExpirationDate { get; set; }

    public IEnumerable<ValidationResult> Validate(ValidationContext validationContext)
    {
        if (ApplicationDate is DateTime applied && ExpirationDate is DateTime expires && expires.Date < applied.Date)
            yield return new ValidationResult("The expiration date must be on or after the application date.", [nameof(ExpirationDate)]);
        if (!string.IsNullOrWhiteSpace(LicenseeSsn) && Infrastructure.Security.Ssn.Normalize(LicenseeSsn) is null)
            yield return new ValidationResult("Enter the SSN as nine digits, for example 123-45-6789.", [nameof(LicenseeSsn)]);
    }
}

public sealed class AnnualReportForm
{
    [Required, Range(1950, 2100), Display(Name = "Report year")]
    public short? ReportYear { get; set; }

    [DataType(DataType.Date), Display(Name = "Date received")]
    public DateTime? ReceivedDate { get; set; }

    [Range(0, 999_999_999_999), Display(Name = "Tons mined")]
    public decimal? TonsMined { get; set; }

    [Range(0, 999_999_999_999), Display(Name = "Estimated mineral value ($)")]
    public decimal? MineralValue { get; set; }

    [Range(0, 99_999_999), Display(Name = "Acres disturbed")]
    public decimal? AcresDisturbed { get; set; }

    [Range(0, 99_999_999), Display(Name = "Acres reclaimed")]
    public decimal? AcresReclaimed { get; set; }

    [Display(Name = "Report complete")]
    public bool Complete { get; set; }
}

public sealed class BlastRecordForm
{
    [Required(ErrorMessage = "Enter the blast date and time."), Display(Name = "Blast date and time")]
    public DateTime? BlastLocalDateTime { get; set; }

    [Range(0, 99.999), Display(Name = "PPV, seismograph 1 (in/s)")]
    public decimal? PpvPrimary { get; set; }

    [Range(0, 99.999), Display(Name = "PPV, seismograph 2 (in/s)")]
    public decimal? PpvSecondary { get; set; }

    [Range(0, 99.999), Display(Name = "PPV, seismograph 3 (in/s)")]
    public decimal? PpvTertiary { get; set; }

    [Range(0, 9999.9), Display(Name = "Peak sound (dB)")]
    public decimal? PeakSoundDb { get; set; }

    [StringLength(200), Display(Name = "Location on site")]
    public string? BlastLocation { get; set; }
}

public abstract class ReceiptLinksForm
{
    [Range(1, int.MaxValue), Display(Name = "Related permit")]
    public int? PermitId { get; set; }

    [Range(1, int.MaxValue), Display(Name = "Related license")]
    public int? LicenseId { get; set; }

    [BindNever] public string? PermitLabel { get; set; }
    [BindNever] public string? LicenseLabel { get; set; }
}

public sealed class EditReceiptLinksForm : ReceiptLinksForm
{
    [BindNever] public FeeReceipt? Receipt { get; set; }
    public int? OriginalPermitId { get; set; }
    public int? OriginalLicenseId { get; set; }
}

public sealed record ReceiptRecordPickerModel(string Kind, int? SelectedId, string? SelectedLabel,
    string? Endpoint = null, string? Legend = null);

public sealed class ReceiptForm : ReceiptLinksForm
{
    [StringLength(30), Display(Name = "Receipt number (leave blank to assign)")]
    public string? ReceiptNumber { get; set; }

    [Required, Display(Name = "Receipt type")]
    public string ReceiptTypeCode { get; set; } = "PERMIT_APP";

    [Required(ErrorMessage = "Enter the amount."), Range(0.01, 99_999_999), Display(Name = "Amount ($)")]
    public decimal? Amount { get; set; }

    [DataType(DataType.Date), Display(Name = "Date received")]
    public DateTime? ReceivedDate { get; set; }

    [StringLength(500), Display(Name = "Notes")]
    public string? Notes { get; set; }

    /// <summary>Random per-form key: submitting the same form twice posts one receipt (see dbo.uspSaveFeeReceipt).</summary>
    public Guid SubmissionKey { get; set; } = Guid.NewGuid();
}

public sealed class BondForm
{
    public int? BondId { get; set; }

    [Required(ErrorMessage = "Enter the bond number."), StringLength(30), Display(Name = "Bond number")]
    public string BondNumber { get; set; } = "";

    [Required(ErrorMessage = "Enter the permit."), Display(Name = "Permit")]
    public int? PermitId { get; set; }

    [Required(ErrorMessage = "Enter the coverage amount."), Range(0.01, 9_999_999_999), Display(Name = "Coverage amount ($)")]
    public decimal? BondAmount { get; set; }

    [Required(ErrorMessage = "Enter the issuing institution."), StringLength(200), Display(Name = "Issuing institution")]
    public string IssuedBy { get; set; } = "";

    [Required, Display(Name = "Bond type")]
    public string BondTypeCode { get; set; } = "SB";

    [Required, Display(Name = "Action type")]
    public string ActionTypeCode { get; set; } = "BOND";

    [Required, DataType(DataType.Date), Display(Name = "Issue date")]
    public DateTime? IssueDate { get; set; } = DateTime.Today;

    [Required, Display(Name = "Bond status")]
    public string BondStatusCode { get; set; } = "PENDING";

    [Required, Display(Name = "MDE decision")]
    public string DecisionCode { get; set; } = "UNDER REVIEW";

    [DataType(DataType.Date), Display(Name = "Replacement due date")]
    public DateTime? ReplacementDueDate { get; set; }
}

public sealed class ViolationForm
{
    [BindNever] public string? PermitLabel { get; set; }
    /// <summary>Random per-form key: submitting the same new-record form twice creates one record.</summary>
    public Guid SubmissionKey { get; set; } = Guid.NewGuid();

    [Required(ErrorMessage = "Choose the permit."), Display(Name = "Permit")]
    public int? PermitId { get; set; }

    [Required(ErrorMessage = "Describe the violation."), StringLength(1000), Display(Name = "Violation description")]
    public string Reason { get; set; } = "";

    [Range(0, 99_999_999), Display(Name = "Penalty ($)")]
    public decimal? PenaltyAmount { get; set; }

    [DataType(DataType.Date), Display(Name = "Date issued")]
    public DateTime? IssuedDate { get; set; } = DateTime.Today;

    [DataType(DataType.Date), Display(Name = "Compliance due date")]
    public DateTime? DueDate { get; set; }
}

public sealed class ViolationFilters
{
    public string? Q { get; set; }
    public string? Status { get; set; }
    public int? CountyId { get; set; }
    public DateTime? IssuedFrom { get; set; }
    public DateTime? IssuedThrough { get; set; }
    public int? Deadline { get; set; }

    public bool IsFiltered => Q is not null || Status is not null || CountyId is not null
        || IssuedFrom is not null || IssuedThrough is not null || Deadline is not null;

    public object RouteValues(int pageNumber, int? id = null, bool? fromGrid = null) => new
    {
        q = Q, status = Status, countyId = CountyId, deadline = Deadline,
        issuedFrom = IssuedFrom?.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture),
        issuedThrough = IssuedThrough?.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture),
        pageNumber = pageNumber > 1 ? pageNumber : (int?)null,
        id, fromGrid,
    };
}

public sealed record ViolationListModel(ViolationFilters Filters, IReadOnlyList<Violation> Recent, PagedResult<Violation> Grid,
    IEnumerable<County> Counties);

public sealed record ViolationListItemModel(Violation Notice, ViolationFilters Filters, int PageNumber, bool InGrid = false);

public sealed class ReceiptFilters
{
    public string? ReceiptQuery { get; set; }
    public string? ReceiptType { get; set; }
    public string? ReceiptStatus { get; set; }
    public DateTime? ReceivedFrom { get; set; }
    public DateTime? ReceivedThrough { get; set; }
}

public sealed class UserEditModel
{
    public int? AppUserId { get; set; }

    [Required(ErrorMessage = "Enter a user name."), StringLength(100), RegularExpression(@"^[A-Za-z0-9._@-]+$",
        ErrorMessage = "Use letters, digits, period, underscore, hyphen or @."), Display(Name = "User name")]
    public string UserName { get; set; } = "";

    [Required(ErrorMessage = "Enter the person's name."), StringLength(200), Display(Name = "Full name")]
    public string DisplayName { get; set; } = "";

    [Required(ErrorMessage = "Enter an e-mail address."), EmailAddress, StringLength(256), Display(Name = "E-mail (receives sign-in codes)")]
    public string Email { get; set; } = "";

    [StringLength(100), Display(Name = "Job title")]
    public string? JobTitle { get; set; }

    [Required, Display(Name = "Role")]
    public string RoleCode { get; set; } = "REVIEWER";

    [Display(Name = "Account active")]
    public bool IsActive { get; set; } = true;

    [DataType(DataType.Password), Display(Name = "Initial password")]
    public string? NewPassword { get; set; }
}

public sealed class SetPasswordModel
{
    public int AppUserId { get; set; }
    public string DisplayName { get; set; } = "";
    public string UserName { get; set; } = "";

    [Required(ErrorMessage = "Enter a new password."), DataType(DataType.Password), Display(Name = "New password")]
    public string NewPassword { get; set; } = "";
}

/// <summary>The soft-delete control: what to delete, where to go back to on failure, and where to go once deleted.</summary>
public sealed record DeleteRecordModel(string EntityType, int Id, string Label, string ReturnUrl, string AfterUrl, bool Compact = false,
    string IdPrefix = "");

/// <summary>The role form: permissions from the catalog (auth.permission), the jurisdiction (all counties or a list), name and code.</summary>
public sealed class RoleEditModel
{
    public int? RoleId { get; set; }

    [Required(ErrorMessage = "Enter a role code."), RegularExpression("^[A-Za-z0-9_]{2,20}$",
        ErrorMessage = "Use 2 to 20 letters, digits or underscores."), Display(Name = "Role code")]
    public string RoleCode { get; set; } = "";

    [Required(ErrorMessage = "Enter a role name."), StringLength(100), Display(Name = "Role name")]
    public string RoleName { get; set; } = "";

    [StringLength(400), Display(Name = "Description")]
    public string? RoleDescription { get; set; }

    public bool SeesAllCounties { get; set; }

    public List<int> CountyIds { get; set; } = [];

    /// <summary>The permission codes ticked on the form.</summary>
    public List<string> PermissionCodes { get; set; } = [];

    public int UserCount { get; set; }
}
