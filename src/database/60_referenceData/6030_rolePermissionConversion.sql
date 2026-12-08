/*
    Initializes role permissions and converts the former global write grants to module-specific grants.
    Existing roles get the same write actions in the record modules they could open. Once the former
    grants are archived, a redeploy leaves administrator changes to role access as saved.
*/
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

BEGIN TRANSACTION;

DECLARE @moduleActions TABLE
(
    moduleCode            VARCHAR (30)   NOT NULL,
    actionCode            VARCHAR (10)   NOT NULL,
    permissionCode        VARCHAR (30)   NOT NULL PRIMARY KEY,
    permissionName        NVARCHAR (100) NOT NULL,
    permissionDescription NVARCHAR (400) NOT NULL,
    sortOrder             INT            NOT NULL
);

INSERT @moduleActions (moduleCode, actionCode, permissionCode, permissionName, permissionDescription, sortOrder)
SELECT p.permissionCode, a.actionCode, CONCAT (p.permissionCode, '.', a.actionCode)
     , CONCAT (p.permissionName, N' - ', a.actionName)
     , CONCAT (a.description, N' in ', p.permissionName, N'.')
     , p.sortOrder + a.actionOrder
  FROM auth.permission AS p
 CROSS JOIN (VALUES ('insert', N'Create', N'Create records', 1),
                    ('update', N'Update', N'Change existing records', 2),
                    ('delete', N'Delete', N'Soft-delete records', 3)) AS a (actionCode, actionName, description, actionOrder)
 WHERE p.permissionCode IN ('permits', 'licenses', 'financials', 'compliance')
   AND p.categoryCode = 'SCREEN'
   AND p.isDeleted = 0;

IF (SELECT COUNT (*) FROM @moduleActions) <> 12
BEGIN
    ;THROW 50000, N'The four record modules must be present in the permission catalog before role grants are converted.', 1;
END;

MERGE auth.permission WITH (HOLDLOCK) AS target
USING @moduleActions AS source
   ON target.permissionCode = source.permissionCode AND target.isDeleted = 0
WHEN MATCHED AND target.permissionName IS DISTINCT FROM source.permissionName THEN
    UPDATE SET permissionName = source.permissionName
WHEN NOT MATCHED BY TARGET THEN
    INSERT (permissionCode, permissionName, permissionDescription, categoryCode, sortOrder)
    VALUES (source.permissionCode, source.permissionName, source.permissionDescription, 'RECORD', source.sortOrder);

-- Initial deployment of a database that still uses the original role flags.
IF NOT EXISTS (SELECT 1 FROM auth.rolePermission)
BEGIN
    INSERT auth.rolePermission (roleId, permissionId)
    SELECT r.roleId, p.permissionId
      FROM auth.role AS r
     CROSS JOIN auth.permission AS p
      LEFT JOIN @moduleActions AS a ON a.permissionCode = p.permissionCode
     WHERE r.isDeleted = 0
       AND p.isDeleted = 0
       AND 1 = CASE
           WHEN p.permissionCode IN ('read', 'permits', 'licenses', 'financials', 'compliance', 'analytics') THEN r.canRead
           WHEN p.permissionCode = 'revealPii' THEN r.canRevealPii
           WHEN p.permissionCode = 'approve' THEN r.canApprove
           WHEN p.permissionCode = 'viewAudit' THEN r.canViewAudit
           WHEN p.permissionCode = 'manageUsers' THEN r.canManageUsers
           WHEN p.permissionCode = 'manageRoles' THEN r.canManageRoles
           WHEN p.permissionCode = 'dictionary' THEN 1
           WHEN r.canRead = 1 AND a.actionCode = 'insert' THEN r.canInsert
           WHEN r.canRead = 1 AND a.actionCode = 'update' THEN r.canUpdate
           WHEN r.canRead = 1 AND a.actionCode = 'delete' THEN r.canDelete
           ELSE 0
       END;
END;

DECLARE @legacyActions TABLE (permissionId INT PRIMARY KEY, actionCode VARCHAR (10) NOT NULL);
INSERT @legacyActions (permissionId, actionCode)
SELECT permissionId, permissionCode
  FROM auth.permission
 WHERE permissionCode IN ('insert', 'update', 'delete') AND isDeleted = 0;

INSERT auth.rolePermission (roleId, permissionId)
SELECT rp.roleId, scoped.permissionId
  FROM auth.rolePermission AS rp
  JOIN @legacyActions AS legacy ON legacy.permissionId = rp.permissionId
  JOIN auth.role AS r ON r.roleId = rp.roleId AND r.isDeleted = 0
  JOIN @moduleActions AS a ON a.actionCode = legacy.actionCode
  JOIN auth.permission AS scoped ON scoped.permissionCode = a.permissionCode AND scoped.isDeleted = 0
 WHERE rp.isDeleted = 0
   AND 2 = (SELECT COUNT (*)
              FROM auth.rolePermission AS existing
              JOIN auth.permission AS p ON p.permissionId = existing.permissionId AND p.isDeleted = 0
             WHERE existing.roleId = rp.roleId AND existing.isDeleted = 0
               AND p.permissionCode IN ('read', a.moduleCode))
   AND NOT EXISTS (SELECT 1 FROM auth.rolePermission AS existing WITH (UPDLOCK, HOLDLOCK)
                    WHERE existing.roleId = rp.roleId AND existing.permissionId = scoped.permissionId AND existing.isDeleted = 0);

UPDATE rp
   SET isDeleted = 1
  FROM auth.rolePermission AS rp
  JOIN @legacyActions AS legacy ON legacy.permissionId = rp.permissionId
 WHERE rp.isDeleted = 0;

UPDATE p
   SET isDeleted = 1
  FROM auth.permission AS p
  JOIN @legacyActions AS legacy ON legacy.permissionId = p.permissionId;

COMMIT TRANSACTION;
GO
