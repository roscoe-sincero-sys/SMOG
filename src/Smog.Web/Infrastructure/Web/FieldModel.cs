using System.Globalization;
using Microsoft.AspNetCore.Mvc.Rendering;
using Microsoft.AspNetCore.Mvc.ViewFeatures;

namespace Smog.Web.Infrastructure.Web;

/// <summary>
/// One USWDS form field rendered by Views/Shared/_Field.cshtml: label, optional hint, error message wired to the input
/// with aria-describedby and aria-invalid, and the posted value re-displayed after a validation failure.
/// Types: text, number, date, datetime-local, email, password, textarea, select, checkbox. NoEcho fields (SSNs) are not
/// re-displayed after a validation failure, so a full SSN never appears in a rendered page.
/// </summary>
public sealed record FieldModel(
    ViewDataDictionary ViewData,
    string Name,
    string Label,
    object? Value = null,
    string Type = "text",
    string? Hint = null,
    string? AutoComplete = null,
    bool Required = false,
    IEnumerable<SelectListItem>? Options = null,
    string? Step = null,
    string? Width = null,
    string? Prefix = null,
    bool NoEcho = false,
    bool Disabled = false)
{
    public string Id => (Prefix ?? "") + Name;
    public string? Error => ViewData.ModelState.TryGetValue(Name, out var entry) && entry.Errors.Count > 0 ? entry.Errors[0].ErrorMessage : null;

    public string? Current
    {
        get
        {
            if (Type == "password" || NoEcho) return null; // secrets and SSNs are never written back into the page
            if (ViewData.ModelState.TryGetValue(Name, out var entry) && entry.AttemptedValue is not null) return entry.AttemptedValue;
            return Value switch
            {
                null => null,
                DateTime d when Type == "date" => d.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture),
                DateTime d when Type == "datetime-local" => d.ToString("yyyy-MM-ddTHH:mm", CultureInfo.InvariantCulture),
                decimal m => m.ToString(CultureInfo.InvariantCulture),
                IFormattable f => f.ToString(null, CultureInfo.InvariantCulture),
                _ => Value.ToString(),
            };
        }
    }

    public bool Checked => ViewData.ModelState.TryGetValue(Name, out var entry) && entry.AttemptedValue is not null
        ? entry.AttemptedValue.Split(',').Contains("true", StringComparer.OrdinalIgnoreCase)
        : Value is true;

    public string DescribedBy => string.Join(' ', new[] { Hint is null ? null : Id + "-hint", Error is null ? null : Id + "-error" }.Where(x => x is not null));
}
