/*
    dbo.feeReceipt

    Fee and fine payments posted to the fiscal ledger.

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
IF OBJECT_ID (N'dbo.feeReceipt', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.feeReceipt
    (
        feeReceiptId             INT              IDENTITY (1, 1) NOT NULL,
        receiptNumber            VARCHAR (30)     NOT NULL,
        receiptTypeCode          VARCHAR (20)     NOT NULL,
        amount                   DECIMAL (12, 2)  NOT NULL,
        receivedDate             DATE             NOT NULL,
        receiptStatusCode        VARCHAR (20)     NOT NULL CONSTRAINT DF_dbo_feeReceipt_receiptStatusCode DEFAULT ('PROCESSED'),
        permitId                 INT              NULL,
        licenseId                INT              NULL,
        notes                    NVARCHAR (500)   NULL,
        isDeleted                BIT              NOT NULL CONSTRAINT DF_dbo_feeReceipt_isDeleted DEFAULT (0),
        deletedBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_feeReceipt_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_feeReceipt_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_feeReceipt_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_feeReceipt_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy               NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_feeReceipt_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc          DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_feeReceipt_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),

        CONSTRAINT PK_dbo_feeReceipt PRIMARY KEY CLUSTERED (feeReceiptId)
    );
END;
GO

-- Added by SMOG-SEC-REVIEW. A table created before then gets the column here; nothing is rebuilt.
IF COL_LENGTH (N'dbo.feeReceipt', N'submissionKey') IS NULL
BEGIN
    ALTER TABLE dbo.feeReceipt ADD submissionKey UNIQUEIDENTIFIER NULL;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_feeReceipt_TypeKnown')
BEGIN
    ALTER TABLE dbo.feeReceipt ADD CONSTRAINT CK_dbo_feeReceipt_TypeKnown CHECK (receiptTypeCode IN ('PERMIT_APP', 'LICENSE_FEE', 'VIOLATION_FINE', 'OTHER'));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_feeReceipt_StatusKnown')
BEGIN
    ALTER TABLE dbo.feeReceipt ADD CONSTRAINT CK_dbo_feeReceipt_StatusKnown CHECK (receiptStatusCode IN ('PROCESSED', 'VOID'));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_feeReceipt_AmountPositive')
BEGIN
    ALTER TABLE dbo.feeReceipt ADD CONSTRAINT CK_dbo_feeReceipt_AmountPositive CHECK (amount > 0);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_dbo_feeReceipt_dbo_permit')
BEGIN
    ALTER TABLE dbo.feeReceipt ADD CONSTRAINT FK_dbo_feeReceipt_dbo_permit FOREIGN KEY (permitId) REFERENCES dbo.permit (permitId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_dbo_feeReceipt_dbo_license')
BEGIN
    ALTER TABLE dbo.feeReceipt ADD CONSTRAINT FK_dbo_feeReceipt_dbo_license FOREIGN KEY (licenseId) REFERENCES dbo.license (licenseId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_dbo_feeReceipt_ReceiptNumber' AND object_id = OBJECT_ID (N'dbo.feeReceipt'))
BEGIN
    CREATE UNIQUE INDEX UX_dbo_feeReceipt_ReceiptNumber ON dbo.feeReceipt (receiptNumber) WHERE isDeleted = 0;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_dbo_feeReceipt_SubmissionKey' AND object_id = OBJECT_ID (N'dbo.feeReceipt'))
BEGIN
    CREATE UNIQUE INDEX UX_dbo_feeReceipt_SubmissionKey ON dbo.feeReceipt (submissionKey) WHERE isDeleted = 0 AND submissionKey IS NOT NULL;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_dbo_feeReceipt_ReceivedDate' AND object_id = OBJECT_ID (N'dbo.feeReceipt'))
BEGIN
    CREATE INDEX IX_dbo_feeReceipt_ReceivedDate ON dbo.feeReceipt (receivedDate);
END;
GO

-- -------------------------------------------------------------------------------------------
-- The audit trigger (templates/table.sql section 4). A DEFAULT fires on INSERT only, so this
-- trigger owns modifiedBy / modifiedDateUtc on UPDATE and stamps deletedBy / deletedDateUtc on
-- a soft delete. feeReceiptId is an IDENTITY column, so it cannot change and the join is sound.
-- -------------------------------------------------------------------------------------------
/***********************************************************************************************************************
ObjectName:   dbo.trg_au_updt_feeReceipt
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Owns the modification and soft-delete audit columns on dbo.feeReceipt. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc when isDeleted transitions 0 -> 1.

========================================================================================================================
Requirements and Key Dependencies:

dbo.feeReceipt and its primary key feeReceiptId (IDENTITY, so it cannot be updated).

========================================================================================================================
Notes:

The actor is SESSION_CONTEXT (N'AppUser'), which the web application sets on every connection, falling back to ORIGINAL_LOGIN ().
An undelete leaves deleted* alone so the record of the delete survives. TRIGGER_NESTLEVEL guards against recursion if
RECURSIVE_TRIGGERS is ever switched on. SET NOCOUNT ON stays on so callers see their own row count once.

========================================================================================================================
Example Usage and Performance:

update dbo.feeReceipt set modifiedBy = modifiedBy where feeReceiptId = 1;   -- audit columns follow automatically

One extra set-based UPDATE per statement touching four columns.

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER TRIGGER dbo.trg_au_updt_feeReceipt
ON dbo.feeReceipt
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
      FROM dbo.feeReceipt AS t
      JOIN inserted AS i ON i.feeReceiptId = t.feeReceiptId
      JOIN deleted  AS d ON d.feeReceiptId = t.feeReceiptId;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Descriptions: the table, every column, and the trigger.
-- -------------------------------------------------------------------------------------------
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @Description = N'Fee and fine payments posted to the fiscal ledger.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @ColumnName  = N'feeReceiptId'
    , @Description = N'Surrogate key (IDENTITY). No business meaning.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @ColumnName  = N'receiptNumber'
    , @Description = N'Fiscal receipt number, e.g. ''RCPT-2026-0001''.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @ColumnName  = N'receiptTypeCode'
    , @Description = N'PERMIT_APP = permit application fee, LICENSE_FEE = license fee, VIOLATION_FINE = violation assessment, OTHER.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @ColumnName  = N'amount'
    , @Description = N'Amount received in dollars.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @ColumnName  = N'receivedDate'
    , @Description = N'Date the payment was received.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @ColumnName  = N'receiptStatusCode'
    , @Description = N'PROCESSED or VOID.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @ColumnName  = N'permitId'
    , @Description = N'Permit the payment relates to, if any. FK to dbo.permit.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @ColumnName  = N'licenseId'
    , @Description = N'License the payment relates to, if any. FK to dbo.license.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @ColumnName  = N'notes'
    , @Description = N'Free-text note entered with the receipt.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @ColumnName  = N'submissionKey'
    , @Description = N'Random key the receipt form carries, so a double-clicked or resubmitted form posts one receipt rather than two. NULL for receipts posted before the key existed.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @ColumnName  = N'isDeleted'
    , @Description = N'Soft-delete flag. 1 = deleted, 0 = active. This database performs no hard deletes; all reads must filter isDeleted = 0.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @ColumnName  = N'deletedBy'
    , @Description = N'Login or application user that soft-deleted the row. Stamped by trg_au_updt_feeReceipt when isDeleted transitions 0 -> 1. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @ColumnName  = N'deletedDateUtc'
    , @Description = N'UTC timestamp of the soft delete. Stamped by trg_au_updt_feeReceipt on an isDeleted 0 -> 1 transition, with the same instant as modifiedDateUtc. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @ColumnName  = N'createdBy'
    , @Description = N'Application user (SESSION_CONTEXT AppUser) or login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @ColumnName  = N'createdDateUtc'
    , @Description = N'UTC timestamp of row insert.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @ColumnName  = N'modifiedBy'
    , @Description = N'Application user or login that last modified the row. Maintained by trg_au_updt_feeReceipt; caller-overridable when a statement names the column explicitly.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'feeReceipt'
    , @ColumnName  = N'modifiedDateUtc'
    , @Description = N'UTC timestamp of last modification. Recomputed by trg_au_updt_feeReceipt on every UPDATE; a caller-supplied value is overwritten.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TRIGGER'
    , @ObjectName  = N'trg_au_updt_feeReceipt'
    , @Description = N'Owns the modification and soft-delete audit columns on dbo.feeReceipt. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc on an isDeleted 0 -> 1 transition.';
GO
