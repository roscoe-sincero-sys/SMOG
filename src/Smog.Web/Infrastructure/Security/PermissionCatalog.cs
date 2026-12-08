using System.Data;
using Dapper;
using Microsoft.Extensions.Caching.Memory;
using Smog.Web.Infrastructure.Data;

namespace Smog.Web.Infrastructure.Security;

/// <summary>One entry of the permission catalog (auth.permission).</summary>
public sealed class PermissionInfo
{
    public string PermissionCode { get; set; } = "";
    public string PermissionName { get; set; } = "";
    public string PermissionDescription { get; set; } = "";

    /// <summary>RECORD, SCREEN or ACTION.</summary>
    public string CategoryCode { get; set; } = "";
    public int SortOrder { get; set; }
    public string? NavGroup { get; set; }
    public string? ScreenUrl { get; set; }
    public string? IconName { get; set; }
    public string? AccentCode { get; set; }

    public bool IsScreen => CategoryCode == "SCREEN";
}

public sealed record RecordModulePermissions(PermissionInfo Screen, IReadOnlyList<PermissionInfo> Actions);

/// <summary>
/// The permission catalog, read from auth.uspGetPermissionCatalog and cached for ten minutes. The Roles screen builds its
/// checkboxes from it and the side menu its links, so a new module appears in both from its catalog row alone.
/// </summary>
public sealed class PermissionCatalog(IServiceScopeFactory scopes, IMemoryCache cache)
{
    public static readonly IReadOnlyDictionary<string, string> CategoryNames = new Dictionary<string, string>
    {
        ["RECORD"] = "Record actions", ["SCREEN"] = "Screens", ["ACTION"] = "Special actions",
    };

    public static IReadOnlyList<RecordModulePermissions> RecordModules(IReadOnlyList<PermissionInfo> catalog)
    {
        var actions = catalog.Where(p => p.CategoryCode == "RECORD").ToLookup(p => Permissions.RecordModule(p.PermissionCode));
        return catalog.Where(p => p.IsScreen && actions.Contains(p.PermissionCode))
            .Select(p => new RecordModulePermissions(p, actions[p.PermissionCode].ToList())).ToList();
    }

    public static string RecordActionLabel(string code) => code[(code.IndexOf('.') + 1)..] switch
    {
        Permissions.Insert => "Create",
        Permissions.Update => "Update",
        Permissions.Delete => "Delete",
        _ => "Read",
    };

    public async Task<IReadOnlyList<PermissionInfo>> GetAsync() =>
        (await cache.GetOrCreateAsync("smog.permissionCatalog", async entry =>
        {
            entry.AbsoluteExpirationRelativeToNow = TimeSpan.FromMinutes(10);
            using var scope = scopes.CreateScope();
            var connections = scope.ServiceProvider.GetRequiredService<ISqlConnectionFactory>();
            return await DbErrors.Translate(async () =>
            {
                await using var conn = await connections.OpenAsAsync(null, null);
                return (IReadOnlyList<PermissionInfo>)(await conn.QueryAsync<PermissionInfo>("auth.uspGetPermissionCatalog",
                    commandType: CommandType.StoredProcedure)).AsList();
            });
        }))!;

    /// <summary>The screens the user may open, in menu order.</summary>
    public async Task<IReadOnlyList<PermissionInfo>> ScreensForAsync(System.Security.Claims.ClaimsPrincipal user) =>
        (await GetAsync()).Where(p => p.IsScreen && user.HasPermission(p.PermissionCode)).OrderBy(p => p.SortOrder).ToList();
}
