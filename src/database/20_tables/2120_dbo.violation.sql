/*
    dbo.violation

    Notices of violation (NOV) issued against permits, and their resolution.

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
IF OBJECT_ID (N'dbo.violation', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.violation
    (
        violationId              INT              IDENTITY (1, 1) NOT NULL,
        violationNumber          VARCHAR (30)     NOT NULL,
        permitId                 INT              NOT NULL,
        reason                   NVARCHAR (1000)  NOT NULL,
        penaltyAmount            DECIMAL (10, 2)  NOT NULL CONSTRAINT DF_dbo_violation_penaltyAmount DEFAULT (0),
        violationStatusCode      VARCHAR (20)     NOT NULL CONSTRAINT DF_dbo_violation_violationStatusCode DEFAULT ('INVESTIGATED'),
        issuedDate               DATE             NOT NULL,
        dueDate                  DATE             NULL,
        resolvedDate             DATE             NULL,
        isDeleted                BIT              NOT NULL CONSTRAINT DF_dbo_violation_isDeleted DEFAULT (0),
        deletedBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_violation_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_violation_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_violation_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_violation_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy               NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_violation_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc          DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_violation_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),

        CONSTRAINT PK_dbo_violation PRIMARY KEY CLUSTERED (violationId)
    );
END;
GO

-- Added by SMOG-SEC-REVIEW. A table created before then gets the column here; nothing is rebuilt.
IF COL_LENGTH (N'dbo.violation', N'submissionKey') IS NULL
BEGIN
    ALTER TABLE dbo.violation ADD submissionKey UNIQUEIDENTIFIER NULL;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_violation_StatusKnown')
BEGIN
    ALTER TABLE dbo.violation ADD CONSTRAINT CK_dbo_violation_StatusKnown CHECK (violationStatusCode IN ('INVESTIGATED', 'RESOLVED'));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_violation_PenaltyNotNegative')
BEGIN
    ALTER TABLE dbo.violation ADD CONSTRAINT CK_dbo_violation_PenaltyNotNegative CHECK (penaltyAmount >= 0);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_dbo_violation_dbo_permit')
BEGIN
    ALTER TABLE dbo.violation ADD CONSTRAINT FK_dbo_violation_dbo_permit FOREIGN KEY (permitId) REFERENCES dbo.permit (permitId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_dbo_violation_ViolationNumber' AND object_id = OBJECT_ID (N'dbo.violation'))
BEGIN
    CREATE UNIQUE INDEX UX_dbo_violation_ViolationNumber ON dbo.violation (violationNumber) WHERE isDeleted = 0;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_dbo_violation_SubmissionKey' AND object_id = OBJECT_ID (N'dbo.violation'))
BEGIN
    CREATE UNIQUE INDEX UX_dbo_violation_SubmissionKey ON dbo.violation (submissionKey) WHERE isDeleted = 0 AND submissionKey IS NOT NULL;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_dbo_violation_PermitId' AND object_id = OBJECT_ID (N'dbo.violation'))
BEGIN
    CREATE INDEX IX_dbo_violation_PermitId ON dbo.violation (permitId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_dbo_violation_CreatedDateUtc' AND object_id = OBJECT_ID (N'dbo.violation'))
BEGIN
    CREATE INDEX IX_dbo_violation_CreatedDateUtc
        ON dbo.violation (createdDateUtc DESC, violationId DESC) INCLUDE (permitId) WHERE isDeleted = 0;
END;
GO

-- -------------------------------------------------------------------------------------------
-- The audit trigger (templates/table.sql section 4). A DEFAULT fires on INSERT only, so this
-- trigger owns modifiedBy / modifiedDateUtc on UPDATE and stamps deletedBy / deletedDateUtc on
-- a soft delete. violationId is an IDENTITY column, so it cannot change and the join is sound.
-- -------------------------------------------------------------------------------------------
/***********************************************************************************************************************
ObjectName:   dbo.trg_au_updt_violation
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Owns the modification and soft-delete audit columns on dbo.violation. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc when isDeleted transitions 0 -> 1.

========================================================================================================================
Requirements and Key Dependencies:

dbo.violation and its primary key violationId (IDENTITY, so it cannot be updated).

========================================================================================================================
Notes:

The actor is SESSION_CONTEXT (N'AppUser'), which the web application sets on every connection, falling back to ORIGINAL_LOGIN ().
An undelete leaves deleted* alone so the record of the delete survives. TRIGGER_NESTLEVEL guards against recursion if
RECURSIVE_TRIGGERS is ever switched on. SET NOCOUNT ON stays on so callers see their own row count once.

========================================================================================================================
Example Usage and Performance:

update dbo.violation set modifiedBy = modifiedBy where violationId = 1;   -- audit columns follow automatically

One extra set-based UPDATE per statement touching four columns.

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER TRIGGER dbo.trg_au_updt_violation
ON dbo.violation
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
      FROM dbo.violation AS t
      JOIN inserted AS i ON i.violationId = t.violationId
      JOIN deleted  AS d ON d.violationId = t.violationId;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Descriptions: the table, every column, and the trigger.
-- -------------------------------------------------------------------------------------------
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @Description = N'Notices of violation (NOV) issued against permits, and their resolution.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @ColumnName  = N'violationId'
    , @Description = N'Surrogate key (IDENTITY). No business meaning.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @ColumnName  = N'violationNumber'
    , @Description = N'Notice number, e.g. ''NV-MP-26-001''.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @ColumnName  = N'permitId'
    , @Description = N'Permit the violation was issued against. FK to dbo.permit.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @ColumnName  = N'reason'
    , @Description = N'Description of the violation.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @ColumnName  = N'penaltyAmount'
    , @Description = N'Assessed penalty in dollars.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @ColumnName  = N'violationStatusCode'
    , @Description = N'INVESTIGATED (open) or RESOLVED.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @ColumnName  = N'issuedDate'
    , @Description = N'Date the notice was issued.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @ColumnName  = N'dueDate'
    , @Description = N'Date by which the permittee must comply.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @ColumnName  = N'resolvedDate'
    , @Description = N'Date compliance was verified.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @ColumnName  = N'submissionKey'
    , @Description = N'Random key the notice of violation form carries, so a double-clicked, retried or resubmitted form creates one notice of violation rather than two. NULL for rows created before the key existed or by data migration.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @ColumnName  = N'isDeleted'
    , @Description = N'Soft-delete flag. 1 = deleted, 0 = active. This database performs no hard deletes; all reads must filter isDeleted = 0.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @ColumnName  = N'deletedBy'
    , @Description = N'Login or application user that soft-deleted the row. Stamped by trg_au_updt_violation when isDeleted transitions 0 -> 1. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @ColumnName  = N'deletedDateUtc'
    , @Description = N'UTC timestamp of the soft delete. Stamped by trg_au_updt_violation on an isDeleted 0 -> 1 transition, with the same instant as modifiedDateUtc. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @ColumnName  = N'createdBy'
    , @Description = N'Application user (SESSION_CONTEXT AppUser) or login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @ColumnName  = N'createdDateUtc'
    , @Description = N'UTC timestamp of row insert.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @ColumnName  = N'modifiedBy'
    , @Description = N'Application user or login that last modified the row. Maintained by trg_au_updt_violation; caller-overridable when a statement names the column explicitly.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'violation'
    , @ColumnName  = N'modifiedDateUtc'
    , @Description = N'UTC timestamp of last modification. Recomputed by trg_au_updt_violation on every UPDATE; a caller-supplied value is overwritten.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TRIGGER'
    , @ObjectName  = N'trg_au_updt_violation'
    , @Description = N'Owns the modification and soft-delete audit columns on dbo.violation. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc on an isDeleted 0 -> 1 transition.';
GO
