/*
    auth.permission

    The catalog of permissions a role can be built from (requirements/RBAC.txt, extended 2026-12-05): the four record actions (read, update, insert, soft-delete), one entry per screen (module), and the special actions (reveal SSN, approve). Screens also carry what the side menu shows: label, address, icon, colour and description. Adding a module is a new row here plus its screen in the application.

    Generated to the ponytail-sql-objects conventions: the seven audit columns, soft delete only,
    DF_/PK_/UX_/IX_/FK_/CK_ naming, the AFTER UPDATE audit trigger, and MS_Description on the
    table and every column. Re-runnable: every CREATE is guarded and nothing is dropped.
*/

SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

-- -------------------------------------------------------------------------------------------
-- 1. The table. Rows come from 60_referenceData/6010_referenceData.sql.
-- -------------------------------------------------------------------------------------------
IF OBJECT_ID (N'auth.permission', N'U') IS NULL
BEGIN
    CREATE TABLE auth.permission
    (
        permissionId             INT              IDENTITY (1, 1) NOT NULL,
        permissionCode           VARCHAR (30)     NOT NULL,
        permissionName           NVARCHAR (100)   NOT NULL,
        permissionDescription    NVARCHAR (400)   NOT NULL,
        categoryCode             VARCHAR (10)     NOT NULL,
        sortOrder                INT              NOT NULL,
        navGroup                 NVARCHAR (50)    NULL,
        screenUrl                VARCHAR (200)    NULL,
        iconName                 VARCHAR (50)     NULL,
        accentCode               VARCHAR (20)     NULL,
        isDeleted                BIT              NOT NULL CONSTRAINT DF_auth_permission_isDeleted DEFAULT (0),
        deletedBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_permission_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_permission_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_permission_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_permission_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy               NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_permission_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc          DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_permission_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),

        CONSTRAINT PK_auth_permission PRIMARY KEY CLUSTERED (permissionId)
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_auth_permission_CategoryKnown')
BEGIN
    ALTER TABLE auth.permission ADD CONSTRAINT CK_auth_permission_CategoryKnown CHECK (categoryCode IN ('RECORD', 'SCREEN', 'ACTION'));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_auth_permission_ScreenHasUrl')
BEGIN
    ALTER TABLE auth.permission ADD CONSTRAINT CK_auth_permission_ScreenHasUrl CHECK (categoryCode <> 'SCREEN' OR screenUrl IS NOT NULL);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_auth_permission_Code' AND object_id = OBJECT_ID (N'auth.permission'))
BEGIN
    CREATE UNIQUE INDEX UX_auth_permission_Code ON auth.permission (permissionCode) WHERE isDeleted = 0;
END;
GO

-- -------------------------------------------------------------------------------------------
-- The audit trigger (templates/table.sql section 4). A DEFAULT fires on INSERT only, so this
-- trigger owns modifiedBy / modifiedDateUtc on UPDATE and stamps deletedBy / deletedDateUtc on
-- a soft delete. permissionId is an IDENTITY column, so it cannot change and the join is sound.
-- -------------------------------------------------------------------------------------------
/***********************************************************************************************************************
ObjectName:   auth.trg_au_updt_permission
Author:       SMOG development team
CreateDate:   2026-12-05
========================================================================================================================
Description:

Owns the modification and soft-delete audit columns on auth.permission. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc when isDeleted transitions 0 -> 1.

========================================================================================================================
Requirements and Key Dependencies:

auth.permission and its primary key permissionId (IDENTITY, so it cannot be updated).

========================================================================================================================
Notes:

The actor is SESSION_CONTEXT (N'AppUser'), which the web application sets on every connection, falling back to ORIGINAL_LOGIN ().
An undelete leaves deleted* alone so the record of the delete survives. TRIGGER_NESTLEVEL guards against recursion if
RECURSIVE_TRIGGERS is ever switched on. SET NOCOUNT ON stays on so callers see their own row count once.

========================================================================================================================
Example Usage and Performance:

update auth.permission set modifiedBy = modifiedBy where permissionId = 1;   -- audit columns follow automatically

One extra set-based UPDATE per statement touching four columns.

========================================================================================================================
Modification History:

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC-2
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER TRIGGER auth.trg_au_updt_permission
ON auth.permission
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
      FROM auth.permission AS t
      JOIN inserted AS i ON i.permissionId = t.permissionId
      JOIN deleted  AS d ON d.permissionId = t.permissionId;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Descriptions: the table, every column, and the trigger.
-- -------------------------------------------------------------------------------------------
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @Description = N'The catalog of permissions a role can be built from (requirements/RBAC.txt, extended 2026-12-05): the four record actions (read, update, insert, soft-delete), one entry per screen (module), and the special actions (reveal SSN, approve). Screens also carry what the side menu shows: label, address, icon, colour and description. Adding a module is a new row here plus its screen in the application.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @ColumnName  = N'permissionId'
    , @Description = N'Surrogate key (IDENTITY). No business meaning.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @ColumnName  = N'permissionCode'
    , @Description = N'Stable code the application and auth.udfActorCan use, e.g. read, insert, permits, analytics, revealPii. Never renamed: roles and code refer to it.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @ColumnName  = N'permissionName'
    , @Description = N'Name shown on the Roles screen and, for screens, in the side menu.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @ColumnName  = N'permissionDescription'
    , @Description = N'What the permission allows. For screens, the module description the side menu shows in its pop-up.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @ColumnName  = N'categoryCode'
    , @Description = N'RECORD (what may be done to records: read, update, insert, delete), SCREEN (access to a module) or ACTION (a special action: reveal SSN, approve).';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @ColumnName  = N'sortOrder'
    , @Description = N'Order on the Roles screen and in the side menu.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @ColumnName  = N'navGroup'
    , @Description = N'Side-menu group heading for a screen, e.g. Core modules. NULL for other categories.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @ColumnName  = N'screenUrl'
    , @Description = N'Address of the screen, e.g. /Permits. Required for screens; NULL otherwise.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @ColumnName  = N'iconName'
    , @Description = N'USWDS sprite icon shown for the screen, e.g. file_present.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @ColumnName  = N'accentCode'
    , @Description = N'Colour of the screen''s icon in the side menu: red, blue, green, orange, purple, teal, gold or slate (CSS classes smog-accent--*).';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @ColumnName  = N'isDeleted'
    , @Description = N'Soft-delete flag. 1 = deleted, 0 = active. This database performs no hard deletes; all reads must filter isDeleted = 0.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @ColumnName  = N'deletedBy'
    , @Description = N'Login or application user that soft-deleted the row. Stamped by trg_au_updt_permission when isDeleted transitions 0 -> 1. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @ColumnName  = N'deletedDateUtc'
    , @Description = N'UTC timestamp of the soft delete. Stamped by trg_au_updt_permission on an isDeleted 0 -> 1 transition, with the same instant as modifiedDateUtc. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @ColumnName  = N'createdBy'
    , @Description = N'Application user (SESSION_CONTEXT AppUser) or login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @ColumnName  = N'createdDateUtc'
    , @Description = N'UTC timestamp of row insert.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @ColumnName  = N'modifiedBy'
    , @Description = N'Application user or login that last modified the row. Maintained by trg_au_updt_permission; caller-overridable when a statement names the column explicitly.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permission'
    , @ColumnName  = N'modifiedDateUtc'
    , @Description = N'UTC timestamp of last modification. Recomputed by trg_au_updt_permission on every UPDATE; a caller-supplied value is overwritten.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TRIGGER'
    , @ObjectName  = N'trg_au_updt_permission'
    , @Description = N'Owns the modification and soft-delete audit columns on auth.permission. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc on an isDeleted 0 -> 1 transition.';
GO
