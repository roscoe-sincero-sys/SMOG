/*
    auth.otpChallenge

    One-time codes for sign-in and password reset, scoped to their original purpose.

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
IF OBJECT_ID (N'auth.otpChallenge', N'U') IS NULL
BEGIN
    CREATE TABLE auth.otpChallenge
    (
        otpChallengeId           BIGINT           IDENTITY (1, 1) NOT NULL,
        challengeToken           UNIQUEIDENTIFIER NOT NULL,
        appUserId                INT              NOT NULL,
        codeHash                 VARBINARY (32)   NOT NULL,
        purposeCode              VARCHAR (20)     NOT NULL CONSTRAINT DF_auth_otpChallenge_purposeCode DEFAULT ('SIGN_IN'),
        recoveryEmailHash        BINARY (32)      NULL,
        expiresUtc               DATETIME2 (3)    NOT NULL,
        attemptCount             INT              NOT NULL CONSTRAINT DF_auth_otpChallenge_attemptCount DEFAULT (0),
        consumedUtc              DATETIME2 (3)    NULL,
        outcomeCode              VARCHAR (20)     NULL,
        ipAddress                VARCHAR (45)     NULL,
        isDeleted                BIT              NOT NULL CONSTRAINT DF_auth_otpChallenge_isDeleted DEFAULT (0),
        deletedBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_otpChallenge_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_otpChallenge_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_otpChallenge_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_otpChallenge_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy               NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_otpChallenge_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc          DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_otpChallenge_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),

        CONSTRAINT PK_auth_otpChallenge PRIMARY KEY CLUSTERED (otpChallengeId)
    );
END;
GO

IF COL_LENGTH (N'auth.otpChallenge', N'purposeCode') IS NULL
BEGIN
    ALTER TABLE auth.otpChallenge ADD purposeCode VARCHAR (20) NOT NULL
        CONSTRAINT DF_auth_otpChallenge_purposeCode DEFAULT ('SIGN_IN') WITH VALUES;
END;
GO

IF COL_LENGTH (N'auth.otpChallenge', N'recoveryEmailHash') IS NULL
BEGIN
    ALTER TABLE auth.otpChallenge ADD recoveryEmailHash BINARY (32) NULL;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_auth_otpChallenge_PurposeKnown')
BEGIN
    ALTER TABLE auth.otpChallenge ADD CONSTRAINT CK_auth_otpChallenge_PurposeKnown CHECK
        ((purposeCode = 'SIGN_IN' AND recoveryEmailHash IS NULL) OR
         (purposeCode = 'PASSWORD_RESET' AND recoveryEmailHash IS NOT NULL));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_auth_otpChallenge_OutcomeKnown')
BEGIN
    ALTER TABLE auth.otpChallenge ADD CONSTRAINT CK_auth_otpChallenge_OutcomeKnown CHECK (outcomeCode IS NULL OR outcomeCode IN ('VERIFIED', 'SUPERSEDED', 'EXPIRED', 'LOCKED'));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_auth_otpChallenge_auth_appUser')
BEGIN
    ALTER TABLE auth.otpChallenge ADD CONSTRAINT FK_auth_otpChallenge_auth_appUser FOREIGN KEY (appUserId) REFERENCES auth.appUser (appUserId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_auth_otpChallenge_Token' AND object_id = OBJECT_ID (N'auth.otpChallenge'))
BEGIN
    CREATE UNIQUE INDEX UX_auth_otpChallenge_Token ON auth.otpChallenge (challengeToken) WHERE isDeleted = 0;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_auth_otpChallenge_AppUserId_ConsumedUtc' AND object_id = OBJECT_ID (N'auth.otpChallenge'))
BEGIN
    CREATE INDEX IX_auth_otpChallenge_AppUserId_ConsumedUtc ON auth.otpChallenge (appUserId, consumedUtc);
END;
GO

-- -------------------------------------------------------------------------------------------
-- The audit trigger (templates/table.sql section 4). A DEFAULT fires on INSERT only, so this
-- trigger owns modifiedBy / modifiedDateUtc on UPDATE and stamps deletedBy / deletedDateUtc on
-- a soft delete. otpChallengeId is an IDENTITY column, so it cannot change and the join is sound.
-- -------------------------------------------------------------------------------------------
/***********************************************************************************************************************
ObjectName:   auth.trg_au_updt_otpChallenge
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Owns the modification and soft-delete audit columns on auth.otpChallenge. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc when isDeleted transitions 0 -> 1.

========================================================================================================================
Requirements and Key Dependencies:

auth.otpChallenge and its primary key otpChallengeId (IDENTITY, so it cannot be updated).

========================================================================================================================
Notes:

The actor is SESSION_CONTEXT (N'AppUser'), which the web application sets on every connection, falling back to ORIGINAL_LOGIN ().
An undelete leaves deleted* alone so the record of the delete survives. TRIGGER_NESTLEVEL guards against recursion if
RECURSIVE_TRIGGERS is ever switched on. SET NOCOUNT ON stays on so callers see their own row count once.

========================================================================================================================
Example Usage and Performance:

update auth.otpChallenge set modifiedBy = modifiedBy where otpChallengeId = 1;   -- audit columns follow automatically

One extra set-based UPDATE per statement touching four columns.

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER TRIGGER auth.trg_au_updt_otpChallenge
ON auth.otpChallenge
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
      FROM auth.otpChallenge AS t
      JOIN inserted AS i ON i.otpChallengeId = t.otpChallengeId
      JOIN deleted  AS d ON d.otpChallengeId = t.otpChallengeId;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Descriptions: the table, every column, and the trigger.
-- -------------------------------------------------------------------------------------------
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @Description = N'One-time codes for sign-in and password reset. Each code can be used only for its recorded purpose before it expires.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'otpChallengeId'
    , @Description = N'Surrogate key (IDENTITY). No business meaning.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'challengeToken'
    , @Description = N'Opaque identifier of the challenge, carried in a protected cookie until the user enters the code.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'appUserId'
    , @Description = N'The user signing in or resetting a password. FK to auth.appUser.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'codeHash'
    , @Description = N'HMAC-SHA256 of the code. The code itself is never stored.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'purposeCode'
    , @Description = N'SIGN_IN or PASSWORD_RESET. Existing challenges retain SIGN_IN.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'recoveryEmailHash'
    , @Description = N'SHA-256 of the registered email at reset-code issuance. A change to the address invalidates the code.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'expiresUtc'
    , @Description = N'UTC time after which the code is refused.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'attemptCount'
    , @Description = N'Number of codes entered against this challenge.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'consumedUtc'
    , @Description = N'UTC time the challenge was closed (verified, superseded, expired or locked). NULL = still open.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'outcomeCode'
    , @Description = N'How the challenge closed: VERIFIED, SUPERSEDED, EXPIRED or LOCKED. NULL while open.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'ipAddress'
    , @Description = N'Client IP address that passed the password step (IPv4 or IPv6).';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'isDeleted'
    , @Description = N'Soft-delete flag. 1 = deleted, 0 = active. This database performs no hard deletes; all reads must filter isDeleted = 0.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'deletedBy'
    , @Description = N'Login or application user that soft-deleted the row. Stamped by trg_au_updt_otpChallenge when isDeleted transitions 0 -> 1. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'deletedDateUtc'
    , @Description = N'UTC timestamp of the soft delete. Stamped by trg_au_updt_otpChallenge on an isDeleted 0 -> 1 transition, with the same instant as modifiedDateUtc. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'createdBy'
    , @Description = N'Application user (SESSION_CONTEXT AppUser) or login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'createdDateUtc'
    , @Description = N'UTC timestamp of row insert.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'modifiedBy'
    , @Description = N'Application user or login that last modified the row. Maintained by trg_au_updt_otpChallenge; caller-overridable when a statement names the column explicitly.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'otpChallenge'
    , @ColumnName  = N'modifiedDateUtc'
    , @Description = N'UTC timestamp of last modification. Recomputed by trg_au_updt_otpChallenge on every UPDATE; a caller-supplied value is overwritten.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TRIGGER'
    , @ObjectName  = N'trg_au_updt_otpChallenge'
    , @Description = N'Owns the modification and soft-delete audit columns on auth.otpChallenge. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc on an isDeleted 0 -> 1 transition.';
GO
