/*
    dbo.license

    Mining operator licenses (SL numbers). One row per licensed company or individual operator.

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
IF OBJECT_ID (N'dbo.license', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.license
    (
        licenseId                INT              IDENTITY (1, 1) NOT NULL,
        licenseNumber            VARCHAR (20)     NULL,
        companyName              NVARCHAR (200)   NOT NULL,
        controlNumber            INT              NULL,
        licenseeSsnCipher        VARBINARY (256)  NULL,
        licenseeSsnLast4         CHAR (4)         NULL,
        federalTaxId             VARCHAR (20)     NULL,
        licenseStatusId          INT              NOT NULL,
        isPaused                 BIT              NOT NULL CONSTRAINT DF_dbo_license_isPaused DEFAULT (0),
        applicationTypeCode      VARCHAR (12)     NOT NULL CONSTRAINT DF_dbo_license_applicationTypeCode DEFAULT ('NEW'),
        sourceLicenseId           INT              NULL,
        rootLicenseId             INT              NULL,
        replacedByLicenseId       INT              NULL,
        actualEndDate            DATE             NULL,
        applicationDate          DATE             NOT NULL,
        expirationDate           DATE             NULL,
        lastActionDate           DATE             NULL,
        isDeleted                BIT              NOT NULL CONSTRAINT DF_dbo_license_isDeleted DEFAULT (0),
        deletedBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_license_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_license_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_license_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_license_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy               NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_license_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc          DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_license_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),

        CONSTRAINT PK_dbo_license PRIMARY KEY CLUSTERED (licenseId)
    );
END;
GO

IF COL_LENGTH (N'dbo.license', N'isPaused') IS NULL
    ALTER TABLE dbo.license ADD isPaused BIT NOT NULL CONSTRAINT DF_dbo_license_isPaused DEFAULT (0);
GO

IF COL_LENGTH (N'dbo.license', N'applicationTypeCode') IS NULL
    ALTER TABLE dbo.license ADD applicationTypeCode VARCHAR (12) NOT NULL CONSTRAINT DF_dbo_license_applicationTypeCode DEFAULT ('NEW');
GO

IF COL_LENGTH (N'dbo.license', N'sourceLicenseId') IS NULL
    ALTER TABLE dbo.license ADD sourceLicenseId INT NULL;
GO

IF COL_LENGTH (N'dbo.license', N'rootLicenseId') IS NULL
    ALTER TABLE dbo.license ADD rootLicenseId INT NULL;
GO

IF COL_LENGTH (N'dbo.license', N'replacedByLicenseId') IS NULL
    ALTER TABLE dbo.license ADD replacedByLicenseId INT NULL;
GO

IF COL_LENGTH (N'dbo.license', N'actualEndDate') IS NULL
    ALTER TABLE dbo.license ADD actualEndDate DATE NULL;
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_dbo_license_SourceLicense')
    ALTER TABLE dbo.license ADD CONSTRAINT FK_dbo_license_SourceLicense FOREIGN KEY (sourceLicenseId) REFERENCES dbo.license (licenseId);
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_dbo_license_RootLicense')
    ALTER TABLE dbo.license ADD CONSTRAINT FK_dbo_license_RootLicense FOREIGN KEY (rootLicenseId) REFERENCES dbo.license (licenseId);
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_dbo_license_ReplacementLicense')
    ALTER TABLE dbo.license ADD CONSTRAINT FK_dbo_license_ReplacementLicense FOREIGN KEY (replacedByLicenseId) REFERENCES dbo.license (licenseId);
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_license_ApplicationLineage')
BEGIN
    ALTER TABLE dbo.license ADD CONSTRAINT CK_dbo_license_ApplicationLineage CHECK
        ((applicationTypeCode = 'NEW' AND sourceLicenseId IS NULL AND rootLicenseId IS NULL)
          OR (applicationTypeCode IN ('RENEWAL') AND sourceLicenseId IS NOT NULL AND rootLicenseId IS NOT NULL
              AND licenseNumber IS NOT NULL));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_dbo_license_SourceLicense' AND object_id = OBJECT_ID (N'dbo.license'))
    CREATE INDEX IX_dbo_license_SourceLicense ON dbo.license (sourceLicenseId);
GO

-- Added by SMOG-SEC-REVIEW. A table created before then gets the column here; nothing is rebuilt.
IF COL_LENGTH (N'dbo.license', N'submissionKey') IS NULL
BEGIN
    ALTER TABLE dbo.license ADD submissionKey UNIQUEIDENTIFIER NULL;
END;
GO

IF COL_LENGTH (N'dbo.license', N'expirationDate') IS NULL
BEGIN
    ALTER TABLE dbo.license ADD expirationDate DATE NULL;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_license_ExpirationDate' AND parent_object_id = OBJECT_ID (N'dbo.license'))
BEGIN
    ALTER TABLE dbo.license ADD CONSTRAINT CK_dbo_license_ExpirationDate CHECK (expirationDate IS NULL OR expirationDate >= applicationDate);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_dbo_license_dbo_licenseStatus')
BEGIN
    ALTER TABLE dbo.license ADD CONSTRAINT FK_dbo_license_dbo_licenseStatus FOREIGN KEY (licenseStatusId) REFERENCES dbo.licenseStatus (licenseStatusId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_dbo_license_LicenseNumber' AND object_id = OBJECT_ID (N'dbo.license'))
BEGIN
    CREATE UNIQUE INDEX UX_dbo_license_LicenseNumber ON dbo.license (licenseNumber) WHERE isDeleted = 0 AND licenseNumber IS NOT NULL AND sourceLicenseId IS NULL;
END
ELSE IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_dbo_license_LicenseNumber'
                AND object_id = OBJECT_ID (N'dbo.license') AND filter_definition NOT LIKE N'%sourceLicenseId%')
BEGIN
    CREATE UNIQUE INDEX UX_dbo_license_LicenseNumber ON dbo.license (licenseNumber)
        WHERE isDeleted = 0 AND licenseNumber IS NOT NULL AND sourceLicenseId IS NULL WITH (DROP_EXISTING = ON);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_dbo_license_SubmissionKey' AND object_id = OBJECT_ID (N'dbo.license'))
BEGIN
    CREATE UNIQUE INDEX UX_dbo_license_SubmissionKey ON dbo.license (submissionKey) WHERE isDeleted = 0 AND submissionKey IS NOT NULL;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_dbo_license_CompanyName' AND object_id = OBJECT_ID (N'dbo.license'))
BEGIN
    CREATE INDEX IX_dbo_license_CompanyName ON dbo.license (companyName);
END;
GO

-- -------------------------------------------------------------------------------------------
-- The audit trigger (templates/table.sql section 4). A DEFAULT fires on INSERT only, so this
-- trigger owns modifiedBy / modifiedDateUtc on UPDATE and stamps deletedBy / deletedDateUtc on
-- a soft delete. licenseId is an IDENTITY column, so it cannot change and the join is sound.
-- -------------------------------------------------------------------------------------------
/***********************************************************************************************************************
ObjectName:   dbo.trg_au_updt_license
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Owns the modification and soft-delete audit columns on dbo.license. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc when isDeleted transitions 0 -> 1.

========================================================================================================================
Requirements and Key Dependencies:

dbo.license and its primary key licenseId (IDENTITY, so it cannot be updated).

========================================================================================================================
Notes:

The actor is SESSION_CONTEXT (N'AppUser'), which the web application sets on every connection, falling back to ORIGINAL_LOGIN ().
An undelete leaves deleted* alone so the record of the delete survives. TRIGGER_NESTLEVEL guards against recursion if
RECURSIVE_TRIGGERS is ever switched on. SET NOCOUNT ON stays on so callers see their own row count once.

========================================================================================================================
Example Usage and Performance:

update dbo.license set modifiedBy = modifiedBy where licenseId = 1;   -- audit columns follow automatically

One extra set-based UPDATE per statement touching four columns.

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER TRIGGER dbo.trg_au_updt_license
ON dbo.license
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
      FROM dbo.license AS t
      JOIN inserted AS i ON i.licenseId = t.licenseId
      JOIN deleted  AS d ON d.licenseId = t.licenseId;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Descriptions: the table, every column, and the trigger.
-- -------------------------------------------------------------------------------------------
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @Description = N'Mining operator licenses (SL numbers). One row per licensed company or individual operator.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'licenseId'
    , @Description = N'Surrogate key (IDENTITY). No business meaning.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'licenseNumber'
    , @Description = N'License number, e.g. ''SL-0862''. NULL until assigned at the Assign License # step.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'companyName'
    , @Description = N'Licensed company or individual.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'controlNumber'
    , @Description = N'Program control number assigned when the application is received.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'licenseeSsnCipher'
    , @Description = N'Licensee Social Security number, AES-256-GCM encrypted by the application. Never returned except to the reveal procedure.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'licenseeSsnLast4'
    , @Description = N'Last four digits of the licensee SSN, for masked display.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'federalTaxId'
    , @Description = N'Federal employer identification number.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'licenseStatusId'
    , @Description = N'Current workflow step. FK to dbo.licenseStatus.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'applicationDate'
    , @Description = N'Date the license application was received.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'isPaused'
    , @Description = N'Whether the license workflow is paused at its current step.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'dbo'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'license'
    , @ColumnName = N'applicationTypeCode'
    , @Description = N'New application or the approved follow-up application type.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'dbo'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'license'
    , @ColumnName = N'sourceLicenseId'
    , @Description = N'The predecessor term addressed by this application.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'dbo'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'license'
    , @ColumnName = N'rootLicenseId'
    , @Description = N'The original record that identifies the permit or license across its history.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'dbo'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'license'
    , @ColumnName = N'replacedByLicenseId'
    , @Description = N'The approved successor term, when one exists.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'dbo'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'license'
    , @ColumnName = N'actualEndDate'
    , @Description = N'Date the term ended or the date through which an extension remains valid.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'expirationDate'
    , @Description = N'Last date on which an issued license is valid when known.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'lastActionDate'
    , @Description = N'Date of the last workflow action on the license.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'submissionKey'
    , @Description = N'Random key the license application form carries, so a double-clicked, retried or resubmitted form creates one license application rather than two. NULL for rows created before the key existed or by data migration.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'isDeleted'
    , @Description = N'Soft-delete flag. 1 = deleted, 0 = active. This database performs no hard deletes; all reads must filter isDeleted = 0.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'deletedBy'
    , @Description = N'Login or application user that soft-deleted the row. Stamped by trg_au_updt_license when isDeleted transitions 0 -> 1. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'deletedDateUtc'
    , @Description = N'UTC timestamp of the soft delete. Stamped by trg_au_updt_license on an isDeleted 0 -> 1 transition, with the same instant as modifiedDateUtc. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'createdBy'
    , @Description = N'Application user (SESSION_CONTEXT AppUser) or login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'createdDateUtc'
    , @Description = N'UTC timestamp of row insert.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'modifiedBy'
    , @Description = N'Application user or login that last modified the row. Maintained by trg_au_updt_license; caller-overridable when a statement names the column explicitly.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'license'
    , @ColumnName  = N'modifiedDateUtc'
    , @Description = N'UTC timestamp of last modification. Recomputed by trg_au_updt_license on every UPDATE; a caller-supplied value is overwritten.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TRIGGER'
    , @ObjectName  = N'trg_au_updt_license'
    , @Description = N'Owns the modification and soft-delete audit columns on dbo.license. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc on an isDeleted 0 -> 1 transition.';
GO
