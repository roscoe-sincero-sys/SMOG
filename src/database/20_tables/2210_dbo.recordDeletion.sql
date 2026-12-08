/*
    dbo.recordDeletion

    Why each record was soft-deleted: one row per deletion made through dbo.uspDeleteRecord, with the reason the user gave. The deleted row itself keeps its data and carries isDeleted = 1, deletedBy and deletedDateUtc.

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
IF OBJECT_ID (N'dbo.recordDeletion', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.recordDeletion
    (
        recordDeletionId         INT              IDENTITY (1, 1) NOT NULL,
        entityType               VARCHAR (20)     NOT NULL,
        entityId                 INT              NOT NULL,
        entityLabel              NVARCHAR (100)   NULL,
        reason                   NVARCHAR (500)   NOT NULL,
        deletedByAppUserId       INT              NOT NULL,
        deletedUtc               DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_recordDeletion_deletedUtc DEFAULT (SYSUTCDATETIME ()),
        isDeleted                BIT              NOT NULL CONSTRAINT DF_dbo_recordDeletion_isDeleted DEFAULT (0),
        deletedBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_recordDeletion_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_recordDeletion_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_recordDeletion_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_recordDeletion_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy               NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_recordDeletion_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc          DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_recordDeletion_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),

        CONSTRAINT PK_dbo_recordDeletion PRIMARY KEY CLUSTERED (recordDeletionId)
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_recordDeletion_EntityKnown')
BEGIN
    ALTER TABLE dbo.recordDeletion ADD CONSTRAINT CK_dbo_recordDeletion_EntityKnown
        CHECK (entityType IN ('PERMIT', 'LICENSE', 'BOND', 'VIOLATION', 'RECEIPT', 'ANNUAL_REPORT', 'BLAST_RECORD'));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_dbo_recordDeletion_auth_appUser')
BEGIN
    ALTER TABLE dbo.recordDeletion ADD CONSTRAINT FK_dbo_recordDeletion_auth_appUser FOREIGN KEY (deletedByAppUserId) REFERENCES auth.appUser (appUserId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_dbo_recordDeletion_EntityType_EntityId' AND object_id = OBJECT_ID (N'dbo.recordDeletion'))
BEGIN
    CREATE INDEX IX_dbo_recordDeletion_EntityType_EntityId ON dbo.recordDeletion (entityType, entityId);
END;
GO

-- -------------------------------------------------------------------------------------------
-- The audit trigger (templates/table.sql section 4). A DEFAULT fires on INSERT only, so this
-- trigger owns modifiedBy / modifiedDateUtc on UPDATE and stamps deletedBy / deletedDateUtc on
-- a soft delete. recordDeletionId is an IDENTITY column, so it cannot change and the join is sound.
-- -------------------------------------------------------------------------------------------
/***********************************************************************************************************************
ObjectName:   dbo.trg_au_updt_recordDeletion
Author:       SMOG development team
CreateDate:   2026-12-05
========================================================================================================================
Description:

Owns the modification and soft-delete audit columns on dbo.recordDeletion. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc when isDeleted transitions 0 -> 1.

========================================================================================================================
Requirements and Key Dependencies:

dbo.recordDeletion and its primary key recordDeletionId (IDENTITY, so it cannot be updated).

========================================================================================================================
Notes:

The actor is SESSION_CONTEXT (N'AppUser'), which the web application sets on every connection, falling back to ORIGINAL_LOGIN ().
An undelete leaves deleted* alone so the record of the delete survives. TRIGGER_NESTLEVEL guards against recursion if
RECURSIVE_TRIGGERS is ever switched on. SET NOCOUNT ON stays on so callers see their own row count once.

========================================================================================================================
Example Usage and Performance:

update dbo.recordDeletion set modifiedBy = modifiedBy where recordDeletionId = 1;   -- audit columns follow automatically

One extra set-based UPDATE per statement touching four columns.

========================================================================================================================
Modification History:

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER TRIGGER dbo.trg_au_updt_recordDeletion
ON dbo.recordDeletion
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
      FROM dbo.recordDeletion AS t
      JOIN inserted AS i ON i.recordDeletionId = t.recordDeletionId
      JOIN deleted  AS d ON d.recordDeletionId = t.recordDeletionId;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Tamper resistance. The schema grants applicationRole INSERT and UPDATE on dbo; this table is a record of who deleted
-- what and why, so the application may write it only through dbo.uspDeleteRecord (ownership chaining).
-- -------------------------------------------------------------------------------------------
IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    DENY INSERT, UPDATE, DELETE ON dbo.recordDeletion TO applicationRole;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Descriptions: the table, every column, and the trigger.
-- -------------------------------------------------------------------------------------------
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recordDeletion'
    , @Description = N'Why each record was soft-deleted: one row per deletion made through dbo.uspDeleteRecord, with the reason the user gave. The deleted row keeps its data and carries isDeleted = 1, deletedBy and deletedDateUtc. Append-only for the application.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recordDeletion'
    , @ColumnName  = N'recordDeletionId'
    , @Description = N'Surrogate key (IDENTITY). No business meaning.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recordDeletion'
    , @ColumnName  = N'entityType'
    , @Description = N'Kind of record deleted: PERMIT, LICENSE, BOND, VIOLATION, RECEIPT, ANNUAL_REPORT or BLAST_RECORD.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recordDeletion'
    , @ColumnName  = N'entityId'
    , @Description = N'Key of the deleted row in its own table (permitId, licenseId, bondId, violationId, feeReceiptId, annualReportId or blastRecordId).';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recordDeletion'
    , @ColumnName  = N'entityLabel'
    , @Description = N'The record''s number or name at the time of deletion, e.g. the permit number, so the row reads without a join.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recordDeletion'
    , @ColumnName  = N'reason'
    , @Description = N'The reason the user gave. Required. Never an SSN: the application redacts SSN-shaped text before saving.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recordDeletion'
    , @ColumnName  = N'deletedByAppUserId'
    , @Description = N'The user who deleted the record. FK to auth.appUser.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recordDeletion'
    , @ColumnName  = N'deletedUtc'
    , @Description = N'UTC time of the deletion.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recordDeletion'
    , @ColumnName  = N'isDeleted'
    , @Description = N'Soft-delete flag. 1 = deleted, 0 = active. This database performs no hard deletes; all reads must filter isDeleted = 0.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recordDeletion'
    , @ColumnName  = N'deletedBy'
    , @Description = N'Login or application user that soft-deleted the row. Stamped by trg_au_updt_recordDeletion when isDeleted transitions 0 -> 1. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recordDeletion'
    , @ColumnName  = N'deletedDateUtc'
    , @Description = N'UTC timestamp of the soft delete. Stamped by trg_au_updt_recordDeletion on an isDeleted 0 -> 1 transition, with the same instant as modifiedDateUtc. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recordDeletion'
    , @ColumnName  = N'createdBy'
    , @Description = N'Application user (SESSION_CONTEXT AppUser) or login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recordDeletion'
    , @ColumnName  = N'createdDateUtc'
    , @Description = N'UTC timestamp of row insert.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recordDeletion'
    , @ColumnName  = N'modifiedBy'
    , @Description = N'Application user or login that last modified the row. Maintained by trg_au_updt_recordDeletion; caller-overridable when a statement names the column explicitly.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recordDeletion'
    , @ColumnName  = N'modifiedDateUtc'
    , @Description = N'UTC timestamp of last modification. Recomputed by trg_au_updt_recordDeletion on every UPDATE; a caller-supplied value is overwritten.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TRIGGER'
    , @ObjectName  = N'trg_au_updt_recordDeletion'
    , @Description = N'Owns the modification and soft-delete audit columns on dbo.recordDeletion. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc on an isDeleted 0 -> 1 transition.';
GO
