/*
    dbo.permit

    Surface mining (SP) and oil and gas (GO) permits. Row-level security restricts county-restricted users to permits in their counties.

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
IF OBJECT_ID (N'dbo.permit', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.permit
    (
        permitId                 INT              IDENTITY (1, 1) NOT NULL,
        permitNumber             VARCHAR (20)     NULL,
        commonName               NVARCHAR (200)   NOT NULL,
        permitTypeCode           CHAR (2)         NOT NULL,
        licenseId                INT              NULL,
        countyId                 INT              NOT NULL,
        permitStatusId           INT              NOT NULL,
        isPaused                 BIT              NOT NULL CONSTRAINT DF_dbo_permit_isPaused DEFAULT (0),
        applicationTypeCode      VARCHAR (12)     NOT NULL CONSTRAINT DF_dbo_permit_applicationTypeCode DEFAULT ('NEW'),
        sourcePermitId           INT              NULL,
        rootPermitId             INT              NULL,
        replacedByPermitId       INT              NULL,
        actualEndDate            DATE             NULL,
        transferConsentConfirmed BIT              NOT NULL CONSTRAINT DF_dbo_permit_transferConsent DEFAULT (0),
        applicationReceivedDate  DATE             NULL,
        reviewerAppUserId        INT              NULL,
        acreage                  DECIMAL (10, 2)  NULL,
        npdesNumber              VARCHAR (20)     NULL,
        sicCode                  VARCHAR (4)      NULL,
        effectiveDate            DATE             NULL,
        expirationDate           DATE             NULL,
        latitude                 DECIMAL (9, 6)   NULL,
        longitude                DECIMAL (9, 6)   NULL,
        ownerFirstName           NVARCHAR (100)   NULL,
        ownerLastName            NVARCHAR (100)   NULL,
        ownerSsnCipher           VARBINARY (256)  NULL,
        ownerSsnLast4            CHAR (4)         NULL,
        federalTaxId             VARCHAR (20)     NULL,
        wetlandAcres             DECIMAL (10, 2)  NULL,
        blastingRequired         BIT              NOT NULL CONSTRAINT DF_dbo_permit_blastingRequired DEFAULT (0),
        reforestationRequired    BIT              NOT NULL CONSTRAINT DF_dbo_permit_reforestationRequired DEFAULT (0),
        bondRatePerAcre          DECIMAL (10, 2)  NOT NULL CONSTRAINT DF_dbo_permit_bondRatePerAcre DEFAULT (1250.00),
        isDeleted                BIT              NOT NULL CONSTRAINT DF_dbo_permit_isDeleted DEFAULT (0),
        deletedBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_permit_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_permit_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_permit_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_permit_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy               NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_permit_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc          DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_permit_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),

        CONSTRAINT PK_dbo_permit PRIMARY KEY CLUSTERED (permitId)
    );
END;
GO

IF COL_LENGTH (N'dbo.permit', N'isPaused') IS NULL
    ALTER TABLE dbo.permit ADD isPaused BIT NOT NULL CONSTRAINT DF_dbo_permit_isPaused DEFAULT (0);
GO

IF COL_LENGTH (N'dbo.permit', N'applicationTypeCode') IS NULL
    ALTER TABLE dbo.permit ADD applicationTypeCode VARCHAR (12) NOT NULL CONSTRAINT DF_dbo_permit_applicationTypeCode DEFAULT ('NEW');
GO

IF COL_LENGTH (N'dbo.permit', N'sourcePermitId') IS NULL
    ALTER TABLE dbo.permit ADD sourcePermitId INT NULL;
GO

IF COL_LENGTH (N'dbo.permit', N'rootPermitId') IS NULL
    ALTER TABLE dbo.permit ADD rootPermitId INT NULL;
GO

IF COL_LENGTH (N'dbo.permit', N'replacedByPermitId') IS NULL
    ALTER TABLE dbo.permit ADD replacedByPermitId INT NULL;
GO

IF COL_LENGTH (N'dbo.permit', N'actualEndDate') IS NULL
    ALTER TABLE dbo.permit ADD actualEndDate DATE NULL;
GO

IF COL_LENGTH (N'dbo.permit', N'transferConsentConfirmed') IS NULL
    ALTER TABLE dbo.permit ADD transferConsentConfirmed BIT NOT NULL CONSTRAINT DF_dbo_permit_transferConsent DEFAULT (0);
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_dbo_permit_SourcePermit')
    ALTER TABLE dbo.permit ADD CONSTRAINT FK_dbo_permit_SourcePermit FOREIGN KEY (sourcePermitId) REFERENCES dbo.permit (permitId);
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_dbo_permit_RootPermit')
    ALTER TABLE dbo.permit ADD CONSTRAINT FK_dbo_permit_RootPermit FOREIGN KEY (rootPermitId) REFERENCES dbo.permit (permitId);
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_dbo_permit_ReplacementPermit')
    ALTER TABLE dbo.permit ADD CONSTRAINT FK_dbo_permit_ReplacementPermit FOREIGN KEY (replacedByPermitId) REFERENCES dbo.permit (permitId);
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_permit_ApplicationLineage')
BEGIN
    ALTER TABLE dbo.permit ADD CONSTRAINT CK_dbo_permit_ApplicationLineage CHECK
        ((applicationTypeCode = 'NEW' AND sourcePermitId IS NULL AND rootPermitId IS NULL)
          OR (applicationTypeCode IN ('RENEWAL', 'TRANSFER', 'MODIFICATION') AND sourcePermitId IS NOT NULL AND rootPermitId IS NOT NULL
              AND permitNumber IS NOT NULL AND permitTypeCode = 'SP'
              AND (applicationTypeCode <> 'TRANSFER' OR transferConsentConfirmed = 1)));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_dbo_permit_SourcePermit' AND object_id = OBJECT_ID (N'dbo.permit'))
    CREATE INDEX IX_dbo_permit_SourcePermit ON dbo.permit (sourcePermitId);
GO

IF COL_LENGTH (N'dbo.permit', N'applicationReceivedDate') IS NULL
    ALTER TABLE dbo.permit ADD applicationReceivedDate DATE NULL;
GO

-- Added by SMOG-SEC-REVIEW. A table created before then gets the column here; nothing is rebuilt.
IF COL_LENGTH (N'dbo.permit', N'submissionKey') IS NULL
BEGIN
    ALTER TABLE dbo.permit ADD submissionKey UNIQUEIDENTIFIER NULL;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_permit_TypeKnown')
BEGIN
    ALTER TABLE dbo.permit ADD CONSTRAINT CK_dbo_permit_TypeKnown CHECK (permitTypeCode IN ('SP', 'GO'));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_permit_Latitude')
BEGIN
    ALTER TABLE dbo.permit ADD CONSTRAINT CK_dbo_permit_Latitude CHECK (latitude IS NULL OR latitude BETWEEN -90 AND 90);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_permit_Longitude')
BEGIN
    ALTER TABLE dbo.permit ADD CONSTRAINT CK_dbo_permit_Longitude CHECK (longitude IS NULL OR longitude BETWEEN -180 AND 180);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_dbo_permit_dbo_license')
BEGIN
    ALTER TABLE dbo.permit ADD CONSTRAINT FK_dbo_permit_dbo_license FOREIGN KEY (licenseId) REFERENCES dbo.license (licenseId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_dbo_permit_dbo_county')
BEGIN
    ALTER TABLE dbo.permit ADD CONSTRAINT FK_dbo_permit_dbo_county FOREIGN KEY (countyId) REFERENCES dbo.county (countyId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_dbo_permit_dbo_permitStatus')
BEGIN
    ALTER TABLE dbo.permit ADD CONSTRAINT FK_dbo_permit_dbo_permitStatus FOREIGN KEY (permitStatusId) REFERENCES dbo.permitStatus (permitStatusId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_dbo_permit_auth_appUser')
BEGIN
    ALTER TABLE dbo.permit ADD CONSTRAINT FK_dbo_permit_auth_appUser FOREIGN KEY (reviewerAppUserId) REFERENCES auth.appUser (appUserId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_dbo_permit_PermitNumber' AND object_id = OBJECT_ID (N'dbo.permit'))
BEGIN
    CREATE UNIQUE INDEX UX_dbo_permit_PermitNumber ON dbo.permit (permitNumber) WHERE isDeleted = 0 AND permitNumber IS NOT NULL AND sourcePermitId IS NULL;
END
ELSE IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_dbo_permit_PermitNumber'
                AND object_id = OBJECT_ID (N'dbo.permit') AND filter_definition NOT LIKE N'%sourcePermitId%')
BEGIN
    CREATE UNIQUE INDEX UX_dbo_permit_PermitNumber ON dbo.permit (permitNumber)
        WHERE isDeleted = 0 AND permitNumber IS NOT NULL AND sourcePermitId IS NULL WITH (DROP_EXISTING = ON);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_dbo_permit_SubmissionKey' AND object_id = OBJECT_ID (N'dbo.permit'))
BEGIN
    CREATE UNIQUE INDEX UX_dbo_permit_SubmissionKey ON dbo.permit (submissionKey) WHERE isDeleted = 0 AND submissionKey IS NOT NULL;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_dbo_permit_CountyId' AND object_id = OBJECT_ID (N'dbo.permit'))
BEGIN
    CREATE INDEX IX_dbo_permit_CountyId ON dbo.permit (countyId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_dbo_permit_LicenseId' AND object_id = OBJECT_ID (N'dbo.permit'))
BEGIN
    CREATE INDEX IX_dbo_permit_LicenseId ON dbo.permit (licenseId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_dbo_permit_PermitStatusId' AND object_id = OBJECT_ID (N'dbo.permit'))
BEGIN
    CREATE INDEX IX_dbo_permit_PermitStatusId ON dbo.permit (permitStatusId);
END;
GO

-- -------------------------------------------------------------------------------------------
-- The audit trigger (templates/table.sql section 4). A DEFAULT fires on INSERT only, so this
-- trigger owns modifiedBy / modifiedDateUtc on UPDATE and stamps deletedBy / deletedDateUtc on
-- a soft delete. permitId is an IDENTITY column, so it cannot change and the join is sound.
-- -------------------------------------------------------------------------------------------
/***********************************************************************************************************************
ObjectName:   dbo.trg_au_updt_permit
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Owns the modification and soft-delete audit columns on dbo.permit. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc when isDeleted transitions 0 -> 1.

========================================================================================================================
Requirements and Key Dependencies:

dbo.permit and its primary key permitId (IDENTITY, so it cannot be updated).

========================================================================================================================
Notes:

The actor is SESSION_CONTEXT (N'AppUser'), which the web application sets on every connection, falling back to ORIGINAL_LOGIN ().
An undelete leaves deleted* alone so the record of the delete survives. TRIGGER_NESTLEVEL guards against recursion if
RECURSIVE_TRIGGERS is ever switched on. SET NOCOUNT ON stays on so callers see their own row count once.

========================================================================================================================
Example Usage and Performance:

update dbo.permit set modifiedBy = modifiedBy where permitId = 1;   -- audit columns follow automatically

One extra set-based UPDATE per statement touching four columns.

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER TRIGGER dbo.trg_au_updt_permit
ON dbo.permit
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
      FROM dbo.permit AS t
      JOIN inserted AS i ON i.permitId = t.permitId
      JOIN deleted  AS d ON d.permitId = t.permitId;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Descriptions: the table, every column, and the trigger.
-- -------------------------------------------------------------------------------------------
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @Description = N'Surface mining (SP) and oil and gas (GO) permits. Row-level security restricts county-restricted users to permits in their counties.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'permitId'
    , @Description = N'Surrogate key (IDENTITY). No business meaning.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'permitNumber'
    , @Description = N'Fiscal-year permit number, e.g. ''27-SP-0001''. NULL until generated at the FY ID Generation step.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'commonName'
    , @Description = N'Common name of the site or permittee, e.g. ''CLEARWATER MINING #4''.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'permitTypeCode'
    , @Description = N'SP = surface mine, GO = oil and gas.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'licenseId'
    , @Description = N'Operator license the permit is held under. FK to dbo.license.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'countyId'
    , @Description = N'County the site is in. Drives row-level security. FK to dbo.county.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'permitStatusId'
    , @Description = N'Current workflow step. FK to dbo.permitStatus.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'reviewerAppUserId'
    , @Description = N'Staff reviewer assigned. FK to auth.appUser.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'acreage'
    , @Description = N'Permitted acreage.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'npdesNumber'
    , @Description = N'NPDES discharge permit number, e.g. ''MD00213''.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'sicCode'
    , @Description = N'Standard Industrial Classification code, e.g. ''1442''.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'effectiveDate'
    , @Description = N'Date the permit takes effect. Set when issued if not already entered.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'applicationReceivedDate'
    , @Description = N'Date the application was received. NULL when the original intake date is unknown.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'isPaused'
    , @Description = N'Whether the permit workflow is paused at its current step.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'dbo'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'permit'
    , @ColumnName = N'applicationTypeCode'
    , @Description = N'New application or the approved follow-up application type.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'dbo'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'permit'
    , @ColumnName = N'sourcePermitId'
    , @Description = N'The predecessor term addressed by this application.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'dbo'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'permit'
    , @ColumnName = N'rootPermitId'
    , @Description = N'The original record that identifies the permit or license across its history.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'dbo'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'permit'
    , @ColumnName = N'replacedByPermitId'
    , @Description = N'The approved successor term, when one exists.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'dbo'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'permit'
    , @ColumnName = N'actualEndDate'
    , @Description = N'Date the term ended or the date through which an extension remains valid.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'dbo'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'permit'
    , @ColumnName = N'transferConsentConfirmed'
    , @Description = N'Whether the current licensee agreed to the transfer.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'expirationDate'
    , @Description = N'Date the permit expires.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'latitude'
    , @Description = N'Site latitude, WGS84 decimal degrees.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'longitude'
    , @Description = N'Site longitude, WGS84 decimal degrees.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'ownerFirstName'
    , @Description = N'Property owner first name.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'ownerLastName'
    , @Description = N'Property owner last name.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'ownerSsnCipher'
    , @Description = N'Owner Social Security number, AES-256-GCM encrypted by the application.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'ownerSsnLast4'
    , @Description = N'Last four digits of the owner SSN, for masked display.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'federalTaxId'
    , @Description = N'Permittee federal tax identification number.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'wetlandAcres'
    , @Description = N'Wetland mitigation acres.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'blastingRequired'
    , @Description = N'1 = blasting is permitted and blast records are expected.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'reforestationRequired'
    , @Description = N'1 = reforestation is required.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'bondRatePerAcre'
    , @Description = N'Reclamation bond rate in dollars per acre; required bond = acreage x rate.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'submissionKey'
    , @Description = N'Random key the permit application form carries, so a double-clicked, retried or resubmitted form creates one permit application rather than two. NULL for rows created before the key existed or by data migration.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'isDeleted'
    , @Description = N'Soft-delete flag. 1 = deleted, 0 = active. This database performs no hard deletes; all reads must filter isDeleted = 0.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'deletedBy'
    , @Description = N'Login or application user that soft-deleted the row. Stamped by trg_au_updt_permit when isDeleted transitions 0 -> 1. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'deletedDateUtc'
    , @Description = N'UTC timestamp of the soft delete. Stamped by trg_au_updt_permit on an isDeleted 0 -> 1 transition, with the same instant as modifiedDateUtc. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'createdBy'
    , @Description = N'Application user (SESSION_CONTEXT AppUser) or login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'createdDateUtc'
    , @Description = N'UTC timestamp of row insert.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'modifiedBy'
    , @Description = N'Application user or login that last modified the row. Maintained by trg_au_updt_permit; caller-overridable when a statement names the column explicitly.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'permit'
    , @ColumnName  = N'modifiedDateUtc'
    , @Description = N'UTC timestamp of last modification. Recomputed by trg_au_updt_permit on every UPDATE; a caller-supplied value is overwritten.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TRIGGER'
    , @ObjectName  = N'trg_au_updt_permit'
    , @Description = N'Owns the modification and soft-delete audit columns on dbo.permit. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc on an isDeleted 0 -> 1 transition.';
GO
