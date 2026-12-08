/*
    auth.roleCounty

    The counties a role's jurisdiction covers, for roles whose seesAllCounties = 0 (requirements/RBAC.txt, permission 9). Row-level security reads it. Replaces the per-user auth.userCounty.

    Generated to the ponytail-sql-objects conventions: the seven audit columns, soft delete only,
    DF_/PK_/UX_/IX_/FK_/CK_ naming, the AFTER UPDATE audit trigger, and MS_Description on the
    table and every column. Re-runnable: every CREATE is guarded and nothing is dropped.

    CONVERSION. When this script creates the table it also copies jurisdiction from the users to their roles, once: a
    county-restricted role gets the counties its users were assigned, but only when all of that role's users had the
    same counties. Where they differed, merging them would widen somebody's access, so the role is left with no counties
    (its users then see no county records) and is listed in the output for an administrator to settle on the Roles
    screen, typically by creating one role per county set.
*/

SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

-- -------------------------------------------------------------------------------------------
-- 1. The table, and the one-time conversion from auth.userCounty.
-- -------------------------------------------------------------------------------------------
IF OBJECT_ID (N'auth.roleCounty', N'U') IS NULL
BEGIN
    CREATE TABLE auth.roleCounty
    (
        roleCountyId             INT              IDENTITY (1, 1) NOT NULL,
        roleId                   INT              NOT NULL,
        countyId                 INT              NOT NULL,
        isDeleted                BIT              NOT NULL CONSTRAINT DF_auth_roleCounty_isDeleted DEFAULT (0),
        deletedBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_roleCounty_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_roleCounty_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_roleCounty_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_roleCounty_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy               NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_roleCounty_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc          DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_roleCounty_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),

        CONSTRAINT PK_auth_roleCounty PRIMARY KEY CLUSTERED (roleCountyId)
    );

    -- Conversion (runs only in the batch that creates the table).
    DECLARE @userSets TABLE (roleId INT, appUserId INT, countySet NVARCHAR (MAX));
    INSERT @userSets (roleId, appUserId, countySet)
    SELECT u.roleId, u.appUserId
         , COALESCE ((SELECT STRING_AGG (CAST (uc.countyId AS NVARCHAR (10)), N',') WITHIN GROUP (ORDER BY uc.countyId)
                        FROM auth.userCounty AS uc
                       WHERE uc.appUserId = u.appUserId AND uc.isDeleted = 0), N'')
      FROM auth.appUser AS u
      JOIN auth.role    AS r ON r.roleId = u.roleId AND r.isDeleted = 0 AND r.seesAllCounties = 0
     WHERE u.isDeleted = 0;

    INSERT auth.roleCounty (roleId, countyId)
    SELECT DISTINCT s.roleId, CAST (v.[value] AS INT)
      FROM @userSets AS s
     CROSS APPLY STRING_SPLIT (s.countySet, N',') AS v
     WHERE s.countySet <> N''
       AND s.roleId IN (SELECT roleId FROM @userSets GROUP BY roleId HAVING COUNT (DISTINCT countySet) = 1);

    SELECT r.roleCode AS roleLeftWithoutCounties
         , N'Its users had different county assignments. Set its counties on the Roles screen.' AS action
      FROM auth.role AS r
     WHERE r.roleId IN (SELECT roleId FROM @userSets GROUP BY roleId HAVING COUNT (DISTINCT countySet) > 1);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_auth_roleCounty_auth_role')
BEGIN
    ALTER TABLE auth.roleCounty ADD CONSTRAINT FK_auth_roleCounty_auth_role FOREIGN KEY (roleId) REFERENCES auth.role (roleId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_auth_roleCounty_dbo_county')
BEGIN
    ALTER TABLE auth.roleCounty ADD CONSTRAINT FK_auth_roleCounty_dbo_county FOREIGN KEY (countyId) REFERENCES dbo.county (countyId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_auth_roleCounty_RoleCounty' AND object_id = OBJECT_ID (N'auth.roleCounty'))
BEGIN
    CREATE UNIQUE INDEX UX_auth_roleCounty_RoleCounty ON auth.roleCounty (roleId, countyId) WHERE isDeleted = 0;
END;
GO

-- -------------------------------------------------------------------------------------------
-- The audit trigger (templates/table.sql section 4). A DEFAULT fires on INSERT only, so this
-- trigger owns modifiedBy / modifiedDateUtc on UPDATE and stamps deletedBy / deletedDateUtc on
-- a soft delete. roleCountyId is an IDENTITY column, so it cannot change and the join is sound.
-- -------------------------------------------------------------------------------------------
/***********************************************************************************************************************
ObjectName:   auth.trg_au_updt_roleCounty
Author:       SMOG development team
CreateDate:   2026-12-05
========================================================================================================================
Description:

Owns the modification and soft-delete audit columns on auth.roleCounty. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc when isDeleted transitions 0 -> 1.

========================================================================================================================
Requirements and Key Dependencies:

auth.roleCounty and its primary key roleCountyId (IDENTITY, so it cannot be updated).

========================================================================================================================
Notes:

The actor is SESSION_CONTEXT (N'AppUser'), which the web application sets on every connection, falling back to ORIGINAL_LOGIN ().
An undelete leaves deleted* alone so the record of the delete survives. TRIGGER_NESTLEVEL guards against recursion if
RECURSIVE_TRIGGERS is ever switched on. SET NOCOUNT ON stays on so callers see their own row count once.

========================================================================================================================
Example Usage and Performance:

update auth.roleCounty set modifiedBy = modifiedBy where roleCountyId = 1;   -- audit columns follow automatically

One extra set-based UPDATE per statement touching four columns.

========================================================================================================================
Modification History:

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER TRIGGER auth.trg_au_updt_roleCounty
ON auth.roleCounty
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
      FROM auth.roleCounty AS t
      JOIN inserted AS i ON i.roleCountyId = t.roleCountyId
      JOIN deleted  AS d ON d.roleCountyId = t.roleCountyId;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Descriptions: the table, every column, and the trigger.
-- -------------------------------------------------------------------------------------------
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'roleCounty'
    , @Description = N'The counties a role''s jurisdiction covers, for roles whose seesAllCounties = 0 (requirements/RBAC.txt, permission 9). Row-level security reads it. Written only by auth.uspSaveRole and auth.uspDeleteRole. Replaces the per-user auth.userCounty.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'roleCounty'
    , @ColumnName  = N'roleCountyId'
    , @Description = N'Surrogate key (IDENTITY). No business meaning.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'roleCounty'
    , @ColumnName  = N'roleId'
    , @Description = N'The role. FK to auth.role.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'roleCounty'
    , @ColumnName  = N'countyId'
    , @Description = N'A county in the role''s jurisdiction. FK to dbo.county.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'roleCounty'
    , @ColumnName  = N'isDeleted'
    , @Description = N'Soft-delete flag. 1 = deleted, 0 = active. This database performs no hard deletes; all reads must filter isDeleted = 0.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'roleCounty'
    , @ColumnName  = N'deletedBy'
    , @Description = N'Login or application user that soft-deleted the row. Stamped by trg_au_updt_roleCounty when isDeleted transitions 0 -> 1. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'roleCounty'
    , @ColumnName  = N'deletedDateUtc'
    , @Description = N'UTC timestamp of the soft delete. Stamped by trg_au_updt_roleCounty on an isDeleted 0 -> 1 transition, with the same instant as modifiedDateUtc. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'roleCounty'
    , @ColumnName  = N'createdBy'
    , @Description = N'Application user (SESSION_CONTEXT AppUser) or login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'roleCounty'
    , @ColumnName  = N'createdDateUtc'
    , @Description = N'UTC timestamp of row insert.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'roleCounty'
    , @ColumnName  = N'modifiedBy'
    , @Description = N'Application user or login that last modified the row. Maintained by trg_au_updt_roleCounty; caller-overridable when a statement names the column explicitly.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'roleCounty'
    , @ColumnName  = N'modifiedDateUtc'
    , @Description = N'UTC timestamp of last modification. Recomputed by trg_au_updt_roleCounty on every UPDATE; a caller-supplied value is overwritten.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TRIGGER'
    , @ObjectName  = N'trg_au_updt_roleCounty'
    , @Description = N'Owns the modification and soft-delete audit columns on auth.roleCounty. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc on an isDeleted 0 -> 1 transition.';
GO
