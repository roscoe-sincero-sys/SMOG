/*
    dbo.county

    Maryland counties and Baltimore City. Permits are located in a county, and row-level security grants county-restricted users access by county.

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
IF OBJECT_ID (N'dbo.county', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.county
    (
        countyId                 INT              IDENTITY (1, 1) NOT NULL,
        countyName               NVARCHAR (50)    NOT NULL,
        fipsCode                 CHAR (5)         NOT NULL,
        isDeleted                BIT              NOT NULL CONSTRAINT DF_dbo_county_isDeleted DEFAULT (0),
        deletedBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_county_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_county_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_county_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_county_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy               NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_county_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc          DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_county_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),

        CONSTRAINT PK_dbo_county PRIMARY KEY CLUSTERED (countyId)
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_dbo_county_Name' AND object_id = OBJECT_ID (N'dbo.county'))
BEGIN
    CREATE UNIQUE INDEX UX_dbo_county_Name ON dbo.county (countyName) WHERE isDeleted = 0;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_dbo_county_Fips' AND object_id = OBJECT_ID (N'dbo.county'))
BEGIN
    CREATE UNIQUE INDEX UX_dbo_county_Fips ON dbo.county (fipsCode) WHERE isDeleted = 0;
END;
GO

-- -------------------------------------------------------------------------------------------
-- The audit trigger (templates/table.sql section 4). A DEFAULT fires on INSERT only, so this
-- trigger owns modifiedBy / modifiedDateUtc on UPDATE and stamps deletedBy / deletedDateUtc on
-- a soft delete. countyId is an IDENTITY column, so it cannot change and the join is sound.
-- -------------------------------------------------------------------------------------------
/***********************************************************************************************************************
ObjectName:   dbo.trg_au_updt_county
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Owns the modification and soft-delete audit columns on dbo.county. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc when isDeleted transitions 0 -> 1.

========================================================================================================================
Requirements and Key Dependencies:

dbo.county and its primary key countyId (IDENTITY, so it cannot be updated).

========================================================================================================================
Notes:

The actor is SESSION_CONTEXT (N'AppUser'), which the web application sets on every connection, falling back to ORIGINAL_LOGIN ().
An undelete leaves deleted* alone so the record of the delete survives. TRIGGER_NESTLEVEL guards against recursion if
RECURSIVE_TRIGGERS is ever switched on. SET NOCOUNT ON stays on so callers see their own row count once.

========================================================================================================================
Example Usage and Performance:

update dbo.county set modifiedBy = modifiedBy where countyId = 1;   -- audit columns follow automatically

One extra set-based UPDATE per statement touching four columns.

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER TRIGGER dbo.trg_au_updt_county
ON dbo.county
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
      FROM dbo.county AS t
      JOIN inserted AS i ON i.countyId = t.countyId
      JOIN deleted  AS d ON d.countyId = t.countyId;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Descriptions: the table, every column, and the trigger.
-- -------------------------------------------------------------------------------------------
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'county'
    , @Description = N'Maryland counties and Baltimore City. Permits are located in a county, and row-level security grants county-restricted users access by county.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'county'
    , @ColumnName  = N'countyId'
    , @Description = N'Surrogate key (IDENTITY). No business meaning.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'county'
    , @ColumnName  = N'countyName'
    , @Description = N'County name as displayed, e.g. ''Garrett County''.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'county'
    , @ColumnName  = N'fipsCode'
    , @Description = N'Five-digit FIPS county code, e.g. ''24023'' for Garrett County.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'county'
    , @ColumnName  = N'isDeleted'
    , @Description = N'Soft-delete flag. 1 = deleted, 0 = active. This database performs no hard deletes; all reads must filter isDeleted = 0.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'county'
    , @ColumnName  = N'deletedBy'
    , @Description = N'Login or application user that soft-deleted the row. Stamped by trg_au_updt_county when isDeleted transitions 0 -> 1. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'county'
    , @ColumnName  = N'deletedDateUtc'
    , @Description = N'UTC timestamp of the soft delete. Stamped by trg_au_updt_county on an isDeleted 0 -> 1 transition, with the same instant as modifiedDateUtc. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'county'
    , @ColumnName  = N'createdBy'
    , @Description = N'Application user (SESSION_CONTEXT AppUser) or login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'county'
    , @ColumnName  = N'createdDateUtc'
    , @Description = N'UTC timestamp of row insert.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'county'
    , @ColumnName  = N'modifiedBy'
    , @Description = N'Application user or login that last modified the row. Maintained by trg_au_updt_county; caller-overridable when a statement names the column explicitly.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'county'
    , @ColumnName  = N'modifiedDateUtc'
    , @Description = N'UTC timestamp of last modification. Recomputed by trg_au_updt_county on every UPDATE; a caller-supplied value is overwritten.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TRIGGER'
    , @ObjectName  = N'trg_au_updt_county'
    , @Description = N'Owns the modification and soft-delete audit columns on dbo.county. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc on an isDeleted 0 -> 1 transition.';
GO
