/*
    auth.userSession

    Signed-in sessions. The authentication cookie names a session here, and the application checks on every request that the session is still active, so signing out, a password change or a change to the user's role, active flag or counties ends the session at once rather than when the cookie expires.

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
IF OBJECT_ID (N'auth.userSession', N'U') IS NULL
BEGIN
    CREATE TABLE auth.userSession
    (
        userSessionId            INT              IDENTITY (1, 1) NOT NULL,
        sessionToken             CHAR (32)        NOT NULL,
        appUserId                INT              NOT NULL,
        startedUtc               DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_userSession_startedUtc DEFAULT (SYSUTCDATETIME ()),
        endedUtc                 DATETIME2 (3)    NULL,
        endReasonCode            VARCHAR (20)     NULL,
        ipAddress                VARCHAR (45)     NULL,
        userAgent                NVARCHAR (400)   NULL,
        isDeleted                BIT              NOT NULL CONSTRAINT DF_auth_userSession_isDeleted DEFAULT (0),
        deletedBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_userSession_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_userSession_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_userSession_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_userSession_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy               NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_userSession_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc          DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_userSession_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),

        CONSTRAINT PK_auth_userSession PRIMARY KEY CLUSTERED (userSessionId)
    );
END;
GO

-- The list of end reasons grew (ADMIN_REVOKED). A CHECK constraint cannot be altered, so the old
-- definition is retired here and the current one is added below. Only the constraint is dropped.
IF EXISTS (SELECT 1 FROM sys.check_constraints
            WHERE name = N'CK_auth_userSession_EndReasonKnown'
              AND definition NOT LIKE N'%ADMIN_REVOKED%')
BEGIN
    ALTER TABLE auth.userSession DROP CONSTRAINT CK_auth_userSession_EndReasonKnown;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_auth_userSession_EndReasonKnown')
BEGIN
    ALTER TABLE auth.userSession ADD CONSTRAINT CK_auth_userSession_EndReasonKnown CHECK (endReasonCode IS NULL OR endReasonCode IN ('LOGOUT', 'ROTATED', 'PASSWORD_CHANGE', 'PRIVILEGE_CHANGE', 'ADMIN_REVOKED'));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_auth_userSession_EndedHasReason')
BEGIN
    ALTER TABLE auth.userSession ADD CONSTRAINT CK_auth_userSession_EndedHasReason CHECK ((endedUtc IS NULL AND endReasonCode IS NULL) OR (endedUtc IS NOT NULL AND endReasonCode IS NOT NULL));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_auth_userSession_auth_appUser')
BEGIN
    ALTER TABLE auth.userSession ADD CONSTRAINT FK_auth_userSession_auth_appUser FOREIGN KEY (appUserId) REFERENCES auth.appUser (appUserId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_auth_userSession_SessionToken' AND object_id = OBJECT_ID (N'auth.userSession'))
BEGIN
    CREATE UNIQUE INDEX UX_auth_userSession_SessionToken ON auth.userSession (sessionToken) WHERE isDeleted = 0;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_auth_userSession_AppUserId_EndedUtc' AND object_id = OBJECT_ID (N'auth.userSession'))
BEGIN
    CREATE INDEX IX_auth_userSession_AppUserId_EndedUtc ON auth.userSession (appUserId, endedUtc);
END;
GO

-- -------------------------------------------------------------------------------------------
-- The audit trigger (templates/table.sql section 4). A DEFAULT fires on INSERT only, so this
-- trigger owns modifiedBy / modifiedDateUtc on UPDATE and stamps deletedBy / deletedDateUtc on
-- a soft delete. userSessionId is an IDENTITY column, so it cannot change and the join is sound.
-- -------------------------------------------------------------------------------------------
/***********************************************************************************************************************
ObjectName:   auth.trg_au_updt_userSession
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Owns the modification and soft-delete audit columns on auth.userSession. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc when isDeleted transitions 0 -> 1.

========================================================================================================================
Requirements and Key Dependencies:

auth.userSession and its primary key userSessionId (IDENTITY, so it cannot be updated).

========================================================================================================================
Notes:

The actor is SESSION_CONTEXT (N'AppUser'), which the web application sets on every connection, falling back to ORIGINAL_LOGIN ().
An undelete leaves deleted* alone so the record of the delete survives. TRIGGER_NESTLEVEL guards against recursion if
RECURSIVE_TRIGGERS is ever switched on. SET NOCOUNT ON stays on so callers see their own row count once.

========================================================================================================================
Example Usage and Performance:

update auth.userSession set modifiedBy = modifiedBy where userSessionId = 1;   -- audit columns follow automatically

One extra set-based UPDATE per statement touching four columns.

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER TRIGGER auth.trg_au_updt_userSession
ON auth.userSession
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
      FROM auth.userSession AS t
      JOIN inserted AS i ON i.userSessionId = t.userSessionId
      JOIN deleted  AS d ON d.userSessionId = t.userSessionId;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Descriptions: the table, every column, and the trigger.
-- -------------------------------------------------------------------------------------------
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userSession'
    , @Description = N'Signed-in sessions. The authentication cookie names a session here, and the application checks on every request that the session is still active, so signing out, a password change or a change to the user''s role, active flag or counties ends the session at once rather than when the cookie expires.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userSession'
    , @ColumnName  = N'userSessionId'
    , @Description = N'Surrogate key (IDENTITY). No business meaning.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userSession'
    , @ColumnName  = N'sessionToken'
    , @Description = N'Random 128-bit session identifier, hex encoded. Carried inside the encrypted authentication cookie and recorded as sessionId in logs.userActivity.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userSession'
    , @ColumnName  = N'appUserId'
    , @Description = N'User the session belongs to. FK to auth.appUser.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userSession'
    , @ColumnName  = N'startedUtc'
    , @Description = N'UTC time the session started. A session older than the configured absolute lifetime is refused even while in use.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userSession'
    , @ColumnName  = N'endedUtc'
    , @Description = N'UTC time the session ended. NULL while the session is active.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userSession'
    , @ColumnName  = N'endReasonCode'
    , @Description = N'Why the session ended: LOGOUT, ROTATED (replaced by a new session), PASSWORD_CHANGE, PRIVILEGE_CHANGE or ADMIN_REVOKED (an administrator signed the user out everywhere).';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userSession'
    , @ColumnName  = N'ipAddress'
    , @Description = N'Client IP address when the session started.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userSession'
    , @ColumnName  = N'userAgent'
    , @Description = N'Client user agent when the session started, truncated to 400 characters.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userSession'
    , @ColumnName  = N'isDeleted'
    , @Description = N'Soft-delete flag. 1 = deleted, 0 = active. This database performs no hard deletes; all reads must filter isDeleted = 0.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userSession'
    , @ColumnName  = N'deletedBy'
    , @Description = N'Login or application user that soft-deleted the row. Stamped by trg_au_updt_userSession when isDeleted transitions 0 -> 1. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userSession'
    , @ColumnName  = N'deletedDateUtc'
    , @Description = N'UTC timestamp of the soft delete. Stamped by trg_au_updt_userSession on an isDeleted 0 -> 1 transition, with the same instant as modifiedDateUtc. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userSession'
    , @ColumnName  = N'createdBy'
    , @Description = N'Application user (SESSION_CONTEXT AppUser) or login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userSession'
    , @ColumnName  = N'createdDateUtc'
    , @Description = N'UTC timestamp of row insert.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userSession'
    , @ColumnName  = N'modifiedBy'
    , @Description = N'Application user or login that last modified the row. Maintained by trg_au_updt_userSession; caller-overridable when a statement names the column explicitly.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userSession'
    , @ColumnName  = N'modifiedDateUtc'
    , @Description = N'UTC timestamp of last modification. Recomputed by trg_au_updt_userSession on every UPDATE; a caller-supplied value is overwritten.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TRIGGER'
    , @ObjectName  = N'trg_au_updt_userSession'
    , @Description = N'Owns the modification and soft-delete audit columns on auth.userSession. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc on an isDeleted 0 -> 1 transition.';
GO
