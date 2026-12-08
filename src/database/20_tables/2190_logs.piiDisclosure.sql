/*
    logs.piiDisclosure

    Every disclosure of a full Social Security number, written by the reveal procedure in the same transaction that returns the value. It is the evidence of who saw which SSN and when, and the counter behind the per-user reveal quota. Append-only for the application.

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
IF OBJECT_ID (N'logs.piiDisclosure', N'U') IS NULL
BEGIN
    CREATE TABLE logs.piiDisclosure
    (
        piiDisclosureId          BIGINT           IDENTITY (1, 1) NOT NULL,
        appUserId                INT              NOT NULL,
        entityType               VARCHAR (10)     NOT NULL,
        entityId                 INT              NOT NULL,
        disclosedUtc             DATETIME2 (3)    NOT NULL CONSTRAINT DF_logs_piiDisclosure_disclosedUtc DEFAULT (SYSUTCDATETIME ()),
        isDeleted                BIT              NOT NULL CONSTRAINT DF_logs_piiDisclosure_isDeleted DEFAULT (0),
        deletedBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_logs_piiDisclosure_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_logs_piiDisclosure_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_logs_piiDisclosure_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_logs_piiDisclosure_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy               NVARCHAR (255)   NOT NULL CONSTRAINT DF_logs_piiDisclosure_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc          DATETIME2 (3)    NOT NULL CONSTRAINT DF_logs_piiDisclosure_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),

        CONSTRAINT PK_logs_piiDisclosure PRIMARY KEY CLUSTERED (piiDisclosureId)
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_logs_piiDisclosure_EntityKnown')
BEGIN
    ALTER TABLE logs.piiDisclosure ADD CONSTRAINT CK_logs_piiDisclosure_EntityKnown CHECK (entityType IN ('PERMIT', 'LICENSE'));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_logs_piiDisclosure_auth_appUser')
BEGIN
    ALTER TABLE logs.piiDisclosure ADD CONSTRAINT FK_logs_piiDisclosure_auth_appUser FOREIGN KEY (appUserId) REFERENCES auth.appUser (appUserId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_logs_piiDisclosure_AppUserId_DisclosedUtc' AND object_id = OBJECT_ID (N'logs.piiDisclosure'))
BEGIN
    CREATE INDEX IX_logs_piiDisclosure_AppUserId_DisclosedUtc ON logs.piiDisclosure (appUserId, disclosedUtc);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_logs_piiDisclosure_EntityType_EntityId' AND object_id = OBJECT_ID (N'logs.piiDisclosure'))
BEGIN
    CREATE INDEX IX_logs_piiDisclosure_EntityType_EntityId ON logs.piiDisclosure (entityType, entityId);
END;
GO

-- -------------------------------------------------------------------------------------------
-- The audit trigger (templates/table.sql section 4). A DEFAULT fires on INSERT only, so this
-- trigger owns modifiedBy / modifiedDateUtc on UPDATE and stamps deletedBy / deletedDateUtc on
-- a soft delete. piiDisclosureId is an IDENTITY column, so it cannot change and the join is sound.
-- -------------------------------------------------------------------------------------------
/***********************************************************************************************************************
ObjectName:   logs.trg_au_updt_piiDisclosure
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Owns the modification and soft-delete audit columns on logs.piiDisclosure. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc when isDeleted transitions 0 -> 1.

========================================================================================================================
Requirements and Key Dependencies:

logs.piiDisclosure and its primary key piiDisclosureId (IDENTITY, so it cannot be updated).

========================================================================================================================
Notes:

The actor is SESSION_CONTEXT (N'AppUser'), which the web application sets on every connection, falling back to ORIGINAL_LOGIN ().
An undelete leaves deleted* alone so the record of the delete survives. TRIGGER_NESTLEVEL guards against recursion if
RECURSIVE_TRIGGERS is ever switched on. SET NOCOUNT ON stays on so callers see their own row count once.

========================================================================================================================
Example Usage and Performance:

update logs.piiDisclosure set modifiedBy = modifiedBy where piiDisclosureId = 1;   -- audit columns follow automatically

One extra set-based UPDATE per statement touching four columns.

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER TRIGGER logs.trg_au_updt_piiDisclosure
ON logs.piiDisclosure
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
      FROM logs.piiDisclosure AS t
      JOIN inserted AS i ON i.piiDisclosureId = t.piiDisclosureId
      JOIN deleted  AS d ON d.piiDisclosureId = t.piiDisclosureId;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Tamper resistance. Written only by dbo.uspGetPermitOwnerSsn and dbo.uspGetLicenseSsn, which reach
-- the table by ownership chaining. The application role may not write it directly.
-- -------------------------------------------------------------------------------------------
IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    DENY INSERT, UPDATE, DELETE ON logs.piiDisclosure TO applicationRole;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Descriptions: the table, every column, and the trigger.
-- -------------------------------------------------------------------------------------------
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'piiDisclosure'
    , @Description = N'Every disclosure of a full Social Security number, written by the reveal procedure in the same transaction that returns the value. It is the evidence of who saw which SSN and when, and the counter behind the per-user reveal quota. Append-only for the application.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'piiDisclosure'
    , @ColumnName  = N'piiDisclosureId'
    , @Description = N'Surrogate key (IDENTITY). No business meaning.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'piiDisclosure'
    , @ColumnName  = N'appUserId'
    , @Description = N'User the full value was disclosed to. FK to auth.appUser.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'piiDisclosure'
    , @ColumnName  = N'entityType'
    , @Description = N'PERMIT (owner SSN) or LICENSE (licensee SSN).';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'piiDisclosure'
    , @ColumnName  = N'entityId'
    , @Description = N'permitId or licenseId, according to entityType.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'piiDisclosure'
    , @ColumnName  = N'disclosedUtc'
    , @Description = N'UTC time the value was disclosed.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'piiDisclosure'
    , @ColumnName  = N'isDeleted'
    , @Description = N'Soft-delete flag. 1 = deleted, 0 = active. This database performs no hard deletes; all reads must filter isDeleted = 0.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'piiDisclosure'
    , @ColumnName  = N'deletedBy'
    , @Description = N'Login or application user that soft-deleted the row. Stamped by trg_au_updt_piiDisclosure when isDeleted transitions 0 -> 1. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'piiDisclosure'
    , @ColumnName  = N'deletedDateUtc'
    , @Description = N'UTC timestamp of the soft delete. Stamped by trg_au_updt_piiDisclosure on an isDeleted 0 -> 1 transition, with the same instant as modifiedDateUtc. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'piiDisclosure'
    , @ColumnName  = N'createdBy'
    , @Description = N'Application user (SESSION_CONTEXT AppUser) or login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'piiDisclosure'
    , @ColumnName  = N'createdDateUtc'
    , @Description = N'UTC timestamp of row insert.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'piiDisclosure'
    , @ColumnName  = N'modifiedBy'
    , @Description = N'Application user or login that last modified the row. Maintained by trg_au_updt_piiDisclosure; caller-overridable when a statement names the column explicitly.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'piiDisclosure'
    , @ColumnName  = N'modifiedDateUtc'
    , @Description = N'UTC timestamp of last modification. Recomputed by trg_au_updt_piiDisclosure on every UPDATE; a caller-supplied value is overwritten.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TRIGGER'
    , @ObjectName  = N'trg_au_updt_piiDisclosure'
    , @Description = N'Owns the modification and soft-delete audit columns on logs.piiDisclosure. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc on an isDeleted 0 -> 1 transition.';
GO
