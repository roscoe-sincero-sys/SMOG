/*
    dbo.bond

    Reclamation bonds posted against permits.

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
IF OBJECT_ID (N'dbo.bond', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.bond
    (
        bondId                   INT              IDENTITY (1, 1) NOT NULL,
        bondNumber               VARCHAR (30)     NOT NULL,
        permitId                 INT              NOT NULL,
        bondAmount               DECIMAL (12, 2)  NOT NULL,
        issuedBy                 NVARCHAR (200)   NOT NULL,
        bondTypeCode             CHAR (2)         NOT NULL,
        actionTypeCode           VARCHAR (20)     NOT NULL,
        issueDate                DATE             NOT NULL,
        bondStatusCode           VARCHAR (20)     NOT NULL CONSTRAINT DF_dbo_bond_bondStatusCode DEFAULT ('PENDING'),
        decisionCode             VARCHAR (20)     NOT NULL CONSTRAINT DF_dbo_bond_decisionCode DEFAULT ('UNDER REVIEW'),
        replacementDueDate       DATE             NULL,
        isDeleted                BIT              NOT NULL CONSTRAINT DF_dbo_bond_isDeleted DEFAULT (0),
        deletedBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_bond_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_bond_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_bond_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_bond_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy               NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_bond_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc          DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_bond_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),

        CONSTRAINT PK_dbo_bond PRIMARY KEY CLUSTERED (bondId)
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_bond_TypeKnown')
BEGIN
    ALTER TABLE dbo.bond ADD CONSTRAINT CK_dbo_bond_TypeKnown CHECK (bondTypeCode IN ('SB', 'CH', 'LC', 'CD'));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_bond_ActionKnown')
BEGIN
    ALTER TABLE dbo.bond ADD CONSTRAINT CK_dbo_bond_ActionKnown CHECK (actionTypeCode IN ('BOND', 'REPLACEMENT'));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_bond_StatusKnown')
BEGIN
    ALTER TABLE dbo.bond ADD CONSTRAINT CK_dbo_bond_StatusKnown CHECK (bondStatusCode IN ('PENDING', 'ISSUED', 'RELEASED'));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_bond_DecisionKnown')
BEGIN
    ALTER TABLE dbo.bond ADD CONSTRAINT CK_dbo_bond_DecisionKnown CHECK (decisionCode IN ('UNDER REVIEW', 'APPROVED', 'DENIED'));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_bond_AmountPositive')
BEGIN
    ALTER TABLE dbo.bond ADD CONSTRAINT CK_dbo_bond_AmountPositive CHECK (bondAmount > 0);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_dbo_bond_dbo_permit')
BEGIN
    ALTER TABLE dbo.bond ADD CONSTRAINT FK_dbo_bond_dbo_permit FOREIGN KEY (permitId) REFERENCES dbo.permit (permitId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_dbo_bond_BondNumber' AND object_id = OBJECT_ID (N'dbo.bond'))
BEGIN
    CREATE UNIQUE INDEX UX_dbo_bond_BondNumber ON dbo.bond (bondNumber) WHERE isDeleted = 0;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_dbo_bond_PermitId' AND object_id = OBJECT_ID (N'dbo.bond'))
BEGIN
    CREATE INDEX IX_dbo_bond_PermitId ON dbo.bond (permitId);
END;
GO

-- -------------------------------------------------------------------------------------------
-- The audit trigger (templates/table.sql section 4). A DEFAULT fires on INSERT only, so this
-- trigger owns modifiedBy / modifiedDateUtc on UPDATE and stamps deletedBy / deletedDateUtc on
-- a soft delete. bondId is an IDENTITY column, so it cannot change and the join is sound.
-- -------------------------------------------------------------------------------------------
/***********************************************************************************************************************
ObjectName:   dbo.trg_au_updt_bond
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Owns the modification and soft-delete audit columns on dbo.bond. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc when isDeleted transitions 0 -> 1.

========================================================================================================================
Requirements and Key Dependencies:

dbo.bond and its primary key bondId (IDENTITY, so it cannot be updated).

========================================================================================================================
Notes:

The actor is SESSION_CONTEXT (N'AppUser'), which the web application sets on every connection, falling back to ORIGINAL_LOGIN ().
An undelete leaves deleted* alone so the record of the delete survives. TRIGGER_NESTLEVEL guards against recursion if
RECURSIVE_TRIGGERS is ever switched on. SET NOCOUNT ON stays on so callers see their own row count once.

========================================================================================================================
Example Usage and Performance:

update dbo.bond set modifiedBy = modifiedBy where bondId = 1;   -- audit columns follow automatically

One extra set-based UPDATE per statement touching four columns.

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER TRIGGER dbo.trg_au_updt_bond
ON dbo.bond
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
      FROM dbo.bond AS t
      JOIN inserted AS i ON i.bondId = t.bondId
      JOIN deleted  AS d ON d.bondId = t.bondId;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Descriptions: the table, every column, and the trigger.
-- -------------------------------------------------------------------------------------------
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @Description = N'Reclamation bonds posted against permits.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'bondId'
    , @Description = N'Surrogate key (IDENTITY). No business meaning.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'bondNumber'
    , @Description = N'Bond number assigned by the issuing institution.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'permitId'
    , @Description = N'Permit the bond secures. FK to dbo.permit.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'bondAmount'
    , @Description = N'Coverage amount in dollars.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'issuedBy'
    , @Description = N'Issuing surety, bank or institution.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'bondTypeCode'
    , @Description = N'SB = surety bond, CH = check, LC = letter of credit, CD = certificate of deposit.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'actionTypeCode'
    , @Description = N'BOND = original bond, REPLACEMENT = replaces an earlier bond.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'issueDate'
    , @Description = N'Date the bond was issued.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'bondStatusCode'
    , @Description = N'PENDING, ISSUED or RELEASED.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'decisionCode'
    , @Description = N'MDE decision: UNDER REVIEW, APPROVED or DENIED.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'replacementDueDate'
    , @Description = N'Date a replacement bond is due (bond grace period), when one is required.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'isDeleted'
    , @Description = N'Soft-delete flag. 1 = deleted, 0 = active. This database performs no hard deletes; all reads must filter isDeleted = 0.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'deletedBy'
    , @Description = N'Login or application user that soft-deleted the row. Stamped by trg_au_updt_bond when isDeleted transitions 0 -> 1. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'deletedDateUtc'
    , @Description = N'UTC timestamp of the soft delete. Stamped by trg_au_updt_bond on an isDeleted 0 -> 1 transition, with the same instant as modifiedDateUtc. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'createdBy'
    , @Description = N'Application user (SESSION_CONTEXT AppUser) or login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'createdDateUtc'
    , @Description = N'UTC timestamp of row insert.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'modifiedBy'
    , @Description = N'Application user or login that last modified the row. Maintained by trg_au_updt_bond; caller-overridable when a statement names the column explicitly.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'bond'
    , @ColumnName  = N'modifiedDateUtc'
    , @Description = N'UTC timestamp of last modification. Recomputed by trg_au_updt_bond on every UPDATE; a caller-supplied value is overwritten.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TRIGGER'
    , @ObjectName  = N'trg_au_updt_bond'
    , @Description = N'Owns the modification and soft-delete audit columns on dbo.bond. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc on an isDeleted 0 -> 1 transition.';
GO
