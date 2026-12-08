/*
    auth.role

    Application roles. Each user holds exactly one role; the flags decide what the user may do and whether row-level security restricts them to assigned counties.

    Generated to the ponytail-sql-objects conventions: the seven audit columns, soft delete only,
    DF_/PK_/UX_/IX_/FK_/CK_ naming, the AFTER UPDATE audit trigger, and MS_Description on the
    table and every column. Re-runnable: every CREATE is guarded and nothing is dropped.
*/

SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

-- -------------------------------------------------------------------------------------------
-- 1. The table.
-- -------------------------------------------------------------------------------------------
IF OBJECT_ID (N'auth.role', N'U') IS NULL
BEGIN
    CREATE TABLE auth.role
    (
        roleId                   INT              IDENTITY (1, 1) NOT NULL,
        roleCode                 VARCHAR (20)     NOT NULL,
        roleName                 NVARCHAR (100)   NOT NULL,
        seesAllCounties          BIT              NOT NULL CONSTRAINT DF_auth_role_seesAllCounties DEFAULT (0),
        canEdit                  BIT              NOT NULL CONSTRAINT DF_auth_role_canEdit DEFAULT (0),
        canApprove               BIT              NOT NULL CONSTRAINT DF_auth_role_canApprove DEFAULT (0),
        canRevealPii             BIT              NOT NULL CONSTRAINT DF_auth_role_canRevealPii DEFAULT (0),
        canViewAudit             BIT              NOT NULL CONSTRAINT DF_auth_role_canViewAudit DEFAULT (0),
        canManageUsers           BIT              NOT NULL CONSTRAINT DF_auth_role_canManageUsers DEFAULT (0),
        isDeleted                BIT              NOT NULL CONSTRAINT DF_auth_role_isDeleted DEFAULT (0),
        deletedBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_role_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_role_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_role_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_role_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy               NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_role_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc          DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_role_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),

        CONSTRAINT PK_auth_role PRIMARY KEY CLUSTERED (roleId)
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_auth_role_Code' AND object_id = OBJECT_ID (N'auth.role'))
BEGIN
    CREATE UNIQUE INDEX UX_auth_role_Code ON auth.role (roleCode) WHERE isDeleted = 0;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Added by SMOG-RBAC (requirements/RBAC.txt). Roles are built from ten permissions:
--   1 canRead  2 canUpdate  3 canInsert  4 canDelete  5 canRevealPii  6 canViewAudit  7 canManageUsers
--   8 canApprove  9 jurisdiction (seesAllCounties, or the counties in auth.roleCounty)  10 canManageRoles
-- canEdit (insert and update together) is superseded by canInsert and canUpdate and is no longer read.
--
-- The first run on an existing database also converts the roles it finds, once: the four built-in roles take the
-- permissions RBAC.txt gives them (Staff Reviewer = "Staff", Auditor gains nothing it lacked: read and audit only, with
-- all counties as decided 2026-12-05), and any other role is mapped from canEdit. After that the Roles screen owns every
-- role; no deployment changes an existing role again.
-- -------------------------------------------------------------------------------------------
IF COL_LENGTH (N'auth.role', N'canRead') IS NULL
BEGIN
    ALTER TABLE auth.role ADD
          canRead         BIT            NOT NULL CONSTRAINT DF_auth_role_canRead         DEFAULT (0)
        , canInsert       BIT            NOT NULL CONSTRAINT DF_auth_role_canInsert       DEFAULT (0)
        , canUpdate       BIT            NOT NULL CONSTRAINT DF_auth_role_canUpdate       DEFAULT (0)
        , canDelete       BIT            NOT NULL CONSTRAINT DF_auth_role_canDelete       DEFAULT (0)
        , canManageRoles  BIT            NOT NULL CONSTRAINT DF_auth_role_canManageRoles  DEFAULT (0)
        , roleDescription NVARCHAR (400) NULL;

    -- One-time conversion. Dynamic, because the new columns do not exist when this batch is compiled.
    EXEC sys.sp_executesql N'
        UPDATE auth.role
           SET canRead        = 1
             , canInsert      = CASE WHEN roleCode IN (''ADMIN'', ''MANAGER'', ''REVIEWER'') THEN 1
                                     WHEN roleCode = ''AUDITOR'' THEN 0 ELSE canEdit END
             , canUpdate      = CASE WHEN roleCode IN (''ADMIN'', ''MANAGER'', ''REVIEWER'') THEN 1
                                     WHEN roleCode = ''AUDITOR'' THEN 0 ELSE canEdit END
             , canDelete      = CASE WHEN roleCode IN (''ADMIN'', ''MANAGER'', ''REVIEWER'') THEN 1
                                     WHEN roleCode = ''AUDITOR'' THEN 0 ELSE canEdit END
             , canRevealPii   = CASE WHEN roleCode IN (''ADMIN'', ''MANAGER'') THEN 1
                                     WHEN roleCode IN (''REVIEWER'', ''AUDITOR'') THEN 0 ELSE canRevealPii END
             , canViewAudit   = CASE WHEN roleCode IN (''ADMIN'', ''MANAGER'', ''AUDITOR'') THEN 1
                                     WHEN roleCode = ''REVIEWER'' THEN 0 ELSE canViewAudit END
             , canManageUsers = CASE WHEN roleCode IN (''ADMIN'', ''MANAGER'') THEN 1
                                     WHEN roleCode IN (''REVIEWER'', ''AUDITOR'') THEN 0 ELSE canManageUsers END
             , canApprove     = CASE WHEN roleCode IN (''ADMIN'', ''MANAGER'') THEN 1
                                     WHEN roleCode IN (''REVIEWER'', ''AUDITOR'') THEN 0 ELSE canApprove END
             , seesAllCounties = CASE WHEN roleCode IN (''ADMIN'', ''MANAGER'', ''AUDITOR'') THEN 1
                                      WHEN roleCode = ''REVIEWER'' THEN 0 ELSE seesAllCounties END
             , canManageRoles = CASE WHEN roleCode = ''ADMIN'' THEN 1 ELSE 0 END
             , roleName       = CASE roleCode WHEN ''ADMIN''    THEN N''Administrator''
                                              WHEN ''MANAGER''  THEN N''Program Manager''
                                              WHEN ''REVIEWER'' THEN N''Staff''
                                              WHEN ''AUDITOR''  THEN N''Auditor''
                                              ELSE roleName END
         WHERE isDeleted = 0;';
END;
GO

-- -------------------------------------------------------------------------------------------
-- The audit trigger (templates/table.sql section 4). A DEFAULT fires on INSERT only, so this
-- trigger owns modifiedBy / modifiedDateUtc on UPDATE and stamps deletedBy / deletedDateUtc on
-- a soft delete. roleId is an IDENTITY column, so it cannot change and the join is sound.
-- -------------------------------------------------------------------------------------------
/***********************************************************************************************************************
ObjectName:   auth.trg_au_updt_role
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Owns the modification and soft-delete audit columns on auth.role. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc when isDeleted transitions 0 -> 1.

========================================================================================================================
Requirements and Key Dependencies:

auth.role and its primary key roleId (IDENTITY, so it cannot be updated).

========================================================================================================================
Notes:

The actor is SESSION_CONTEXT (N'AppUser'), which the web application sets on every connection, falling back to ORIGINAL_LOGIN ().
An undelete leaves deleted* alone so the record of the delete survives. TRIGGER_NESTLEVEL guards against recursion if
RECURSIVE_TRIGGERS is ever switched on. SET NOCOUNT ON stays on so callers see their own row count once.

========================================================================================================================
Example Usage and Performance:

update auth.role set modifiedBy = modifiedBy where roleId = 1;   -- audit columns follow automatically

One extra set-based UPDATE per statement touching four columns.

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER TRIGGER auth.trg_au_updt_role
ON auth.role
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM inserted) RETURN;

    IF TRIGGER_NESTLEVEL (@@PROCID, 'AFTER', 'DML') > 1 RETURN;

    DECLARE @Now   DATETIME2 (3)  = SYSUTCDATETIME (),
            @Actor NVARCHAR (255) = COALESCE (NULLIF (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), N''), ORIGINAL_LOGIN ());

    UPDATE t
       SET t.modifiedDateUtc = @Now,
           t.modifiedBy      = CASE WHEN UPDATE (modifiedBy)
                                    THEN COALESCE (NULLIF (i.modifiedBy, N''), @Actor)
                                    ELSE @Actor
                               END,
           t.deletedBy       = CASE WHEN d.isDeleted = 0 AND i.isDeleted = 1 THEN @Actor ELSE t.deletedBy      END,
           t.deletedDateUtc  = CASE WHEN d.isDeleted = 0 AND i.isDeleted = 1 THEN @Now   ELSE t.deletedDateUtc END
      FROM auth.role AS t
      JOIN inserted AS i ON i.roleId = t.roleId
      JOIN deleted  AS d ON d.roleId = t.roleId;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Descriptions: the table, every column, and the trigger.
-- -------------------------------------------------------------------------------------------
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @Description = N'Application roles, managed on the Roles screen. Each user holds exactly one role. A role is built from the permissions in auth.permission (record actions, screens and special actions), held in auth.rolePermission, plus its jurisdiction: all counties (seesAllCounties) or the counties in auth.roleCounty.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'roleId'
    , @Description = N'Surrogate key (IDENTITY). No business meaning.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'roleCode'
    , @Description = N'Stable role code: ADMIN, MANAGER, REVIEWER, AUDITOR.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'roleName'
    , @Description = N'Display name of the role.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'seesAllCounties'
    , @Description = N'Permission 9, jurisdiction. 1 = all counties; 0 = only the counties listed for the role in auth.roleCounty.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'canEdit'
    , @Description = N'Superseded by canInsert and canUpdate (SMOG-RBAC) and no longer read. Kept because columns are never dropped.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'canApprove'
    , @Description = N'Superseded by auth.rolePermission (SMOG-RBAC-2): permissions are now rows, one per role and permission, from the catalog in auth.permission. Copied there once by 6030_rolePermissionConversion.sql; no longer read.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'canRevealPii'
    , @Description = N'Superseded by auth.rolePermission (SMOG-RBAC-2): permissions are now rows, one per role and permission, from the catalog in auth.permission. Copied there once by 6030_rolePermissionConversion.sql; no longer read.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'canViewAudit'
    , @Description = N'Superseded by auth.rolePermission (SMOG-RBAC-2): permissions are now rows, one per role and permission, from the catalog in auth.permission. Copied there once by 6030_rolePermissionConversion.sql; no longer read.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'canManageUsers'
    , @Description = N'Superseded by auth.rolePermission (SMOG-RBAC-2): permissions are now rows, one per role and permission, from the catalog in auth.permission. Copied there once by 6030_rolePermissionConversion.sql; no longer read.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'isDeleted'
    , @Description = N'Soft-delete flag. 1 = deleted, 0 = active. This database performs no hard deletes; all reads must filter isDeleted = 0.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'deletedBy'
    , @Description = N'Login or application user that soft-deleted the row. Stamped by trg_au_updt_role when isDeleted transitions 0 -> 1. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'deletedDateUtc'
    , @Description = N'UTC timestamp of the soft delete. Stamped by trg_au_updt_role on an isDeleted 0 -> 1 transition, with the same instant as modifiedDateUtc. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'createdBy'
    , @Description = N'Application user (SESSION_CONTEXT AppUser) or login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'createdDateUtc'
    , @Description = N'UTC timestamp of row insert.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'modifiedBy'
    , @Description = N'Application user or login that last modified the row. Maintained by trg_au_updt_role; caller-overridable when a statement names the column explicitly.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'modifiedDateUtc'
    , @Description = N'UTC timestamp of last modification. Recomputed by trg_au_updt_role on every UPDATE; a caller-supplied value is overwritten.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TRIGGER'
    , @ObjectName  = N'trg_au_updt_role'
    , @Description = N'Owns the modification and soft-delete audit columns on auth.role. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc on an isDeleted 0 -> 1 transition.';
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'canRead'
    , @Description = N'Superseded by auth.rolePermission (SMOG-RBAC-2): permissions are now rows, one per role and permission, from the catalog in auth.permission. Copied there once by 6030_rolePermissionConversion.sql; no longer read.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'canUpdate'
    , @Description = N'Superseded by auth.rolePermission (SMOG-RBAC-2): permissions are now rows, one per role and permission, from the catalog in auth.permission. Copied there once by 6030_rolePermissionConversion.sql; no longer read.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'canInsert'
    , @Description = N'Superseded by auth.rolePermission (SMOG-RBAC-2): permissions are now rows, one per role and permission, from the catalog in auth.permission. Copied there once by 6030_rolePermissionConversion.sql; no longer read.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'canDelete'
    , @Description = N'Superseded by auth.rolePermission (SMOG-RBAC-2): permissions are now rows, one per role and permission, from the catalog in auth.permission. Copied there once by 6030_rolePermissionConversion.sql; no longer read.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'canManageRoles'
    , @Description = N'Superseded by auth.rolePermission (SMOG-RBAC-2): permissions are now rows, one per role and permission, from the catalog in auth.permission. Copied there once by 6030_rolePermissionConversion.sql; no longer read.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'role'
    , @ColumnName  = N'roleDescription'
    , @Description = N'Optional note on what the role is for, shown on the Roles screen.';
GO
