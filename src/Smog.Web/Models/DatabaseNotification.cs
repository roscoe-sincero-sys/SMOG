namespace Smog.Web.Models;

public sealed class DatabaseNotification
{
    public long DatabaseSignatureId { get; set; }
    public string EventType { get; set; } = "";
    public string EventPriority { get; set; } = "";
    public string? ObjectType { get; set; }
    public string? SchemaName { get; set; }
    public string? ObjectName { get; set; }
    public string? LoginName { get; set; }
    public string? HostName { get; set; }
    public string? IpAddress { get; set; }
    public DateTime CreatedDateUtc { get; set; }

    public string ChangedObject => string.IsNullOrWhiteSpace(ObjectName) ? ObjectType ?? "Database object"
        : string.IsNullOrWhiteSpace(SchemaName) ? ObjectName : $"{SchemaName}.{ObjectName}";

    public string Action => EventPriority switch
    {
        "CAUTION" => "created",
        "CRITICAL" => "deleted",
        _ => "updated",
    };
}

public sealed record DatabaseNotificationInbox(bool IsConfigured, bool HasBaseline, bool HasChanged, bool HasUnread,
    PagedResult<DatabaseNotification> Notifications)
{
    public bool ShowWarning => HasChanged && (!HasBaseline || HasUnread);

    public long? ReadThroughId => HasUnread && Notifications.PageNumber == 1
        ? Notifications.Items.FirstOrDefault()?.DatabaseSignatureId : null;
}
