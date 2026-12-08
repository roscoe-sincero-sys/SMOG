/*
    logs.userActivity

    Audit trail of user interactions: sign-in events, page and API requests, searches, record changes, PII reveals and access denials. Used to investigate unusual activity and to reconstruct a user's actions after a suspected breach. Append-only for the application: written only through logs.uspInsertUserActivityBatch.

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
IF OBJECT_ID (N'logs.userActivity', N'U') IS NULL
BEGIN
    CREATE TABLE logs.userActivity
    (
        userActivityId           BIGINT           IDENTITY (1, 1) NOT NULL,
        occurredUtc              DATETIME2 (3)    NOT NULL,
        appUserId                INT              NULL,
        userName                 NVARCHAR (100)   NULL,
        sessionId                VARCHAR (64)     NULL,
        eventType                VARCHAR (40)     NOT NULL,
        httpMethod               VARCHAR (10)     NULL,
        requestPath              NVARCHAR (400)   NULL,
        entityType               VARCHAR (30)     NULL,
        entityKey                NVARCHAR (50)    NULL,
        statusCode               INT              NULL,
        durationMs               INT              NULL,
        ipAddress                VARCHAR (45)     NULL,
        proxyIpAddress           VARCHAR (45)     NULL,
        userAgent                NVARCHAR (400)   NULL,
        outcome                  VARCHAR (20)     NULL,
        details                  NVARCHAR (2000)  NULL,
        isDeleted                BIT              NOT NULL CONSTRAINT DF_logs_userActivity_isDeleted DEFAULT (0),
        deletedBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_logs_userActivity_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_logs_userActivity_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_logs_userActivity_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_logs_userActivity_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy               NVARCHAR (255)   NOT NULL CONSTRAINT DF_logs_userActivity_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc          DATETIME2 (3)    NOT NULL CONSTRAINT DF_logs_userActivity_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),

        CONSTRAINT PK_logs_userActivity PRIMARY KEY CLUSTERED (userActivityId)
    );
END;
GO

IF COL_LENGTH (N'logs.userActivity', N'proxyIpAddress') IS NULL
BEGIN
    ALTER TABLE logs.userActivity ADD proxyIpAddress VARCHAR (45) NULL;
END;
GO

-- Added by SMOG-SEC-REVIEW. A table created before then gets the column here; nothing is rebuilt.
IF COL_LENGTH (N'logs.userActivity', N'correlationId') IS NULL
BEGIN
    ALTER TABLE logs.userActivity ADD correlationId VARCHAR (64) NULL;
END;
GO

-- Added by SMOG-LOG-HARDENING (security logging hardening checklist). Structured, versioned event fields, each added
-- by its own guard so a populated table converges without a rebuild. Rows written before then hold NULL in all of them.
IF COL_LENGTH (N'logs.userActivity', N'eventId') IS NULL
BEGIN
    ALTER TABLE logs.userActivity ADD eventId UNIQUEIDENTIFIER NULL;
END;
GO
IF COL_LENGTH (N'logs.userActivity', N'schemaVersion') IS NULL
BEGIN
    ALTER TABLE logs.userActivity ADD schemaVersion TINYINT NULL;
END;
GO
IF COL_LENGTH (N'logs.userActivity', N'actorType') IS NULL
BEGIN
    ALTER TABLE logs.userActivity ADD actorType VARCHAR (10) NULL;
END;
GO
IF COL_LENGTH (N'logs.userActivity', N'routeTemplate') IS NULL
BEGIN
    ALTER TABLE logs.userActivity ADD routeTemplate VARCHAR (100) NULL;
END;
GO
IF COL_LENGTH (N'logs.userActivity', N'reasonCode') IS NULL
BEGIN
    ALTER TABLE logs.userActivity ADD reasonCode VARCHAR (40) NULL;
END;
GO
IF COL_LENGTH (N'logs.userActivity', N'disclosure') IS NULL
BEGIN
    ALTER TABLE logs.userActivity ADD disclosure VARCHAR (10) NULL;
END;
GO
IF COL_LENGTH (N'logs.userActivity', N'resultCount') IS NULL
BEGIN
    ALTER TABLE logs.userActivity ADD resultCount INT NULL;
END;
GO
IF COL_LENGTH (N'logs.userActivity', N'environmentName') IS NULL
BEGIN
    ALTER TABLE logs.userActivity ADD environmentName VARCHAR (20) NULL;
END;
GO
IF COL_LENGTH (N'logs.userActivity', N'hostName') IS NULL
BEGIN
    ALTER TABLE logs.userActivity ADD hostName NVARCHAR (64) NULL;
END;
GO
IF COL_LENGTH (N'logs.userActivity', N'instanceId') IS NULL
BEGIN
    ALTER TABLE logs.userActivity ADD instanceId VARCHAR (32) NULL;
END;
GO
IF COL_LENGTH (N'logs.userActivity', N'sequenceNumber') IS NULL
BEGIN
    ALTER TABLE logs.userActivity ADD sequenceNumber BIGINT NULL;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_logs_userActivity_ActorTypeKnown')
BEGIN
    ALTER TABLE logs.userActivity ADD CONSTRAINT CK_logs_userActivity_ActorTypeKnown
        CHECK (actorType IS NULL OR actorType IN ('USER', 'ANONYMOUS', 'SERVICE'));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_logs_userActivity_DisclosureKnown')
BEGIN
    ALTER TABLE logs.userActivity ADD CONSTRAINT CK_logs_userActivity_DisclosureKnown
        CHECK (disclosure IS NULL OR disclosure IN ('FULL', 'MASKED', 'NONE'));
END;
GO

-- One row per event id: a batch retried after a lost acknowledgement, or replayed from the spool, is not recorded twice.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_logs_userActivity_EventId' AND object_id = OBJECT_ID (N'logs.userActivity'))
BEGIN
    CREATE UNIQUE INDEX UX_logs_userActivity_EventId ON logs.userActivity (eventId) WHERE isDeleted = 0 AND eventId IS NOT NULL;
END;
GO

-- Completeness checks look for gaps in each writer instance's sequence.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_logs_userActivity_InstanceId_SequenceNumber' AND object_id = OBJECT_ID (N'logs.userActivity'))
BEGIN
    CREATE INDEX IX_logs_userActivity_InstanceId_SequenceNumber ON logs.userActivity (instanceId, sequenceNumber)
        INCLUDE (occurredUtc, hostName, eventType) WHERE instanceId IS NOT NULL;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_logs_userActivity_OccurredUtc' AND object_id = OBJECT_ID (N'logs.userActivity'))
BEGIN
    CREATE INDEX IX_logs_userActivity_OccurredUtc ON logs.userActivity (occurredUtc);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_logs_userActivity_AppUserId_OccurredUtc' AND object_id = OBJECT_ID (N'logs.userActivity'))
BEGIN
    CREATE INDEX IX_logs_userActivity_AppUserId_OccurredUtc ON logs.userActivity (appUserId, occurredUtc);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_logs_userActivity_EventType_OccurredUtc' AND object_id = OBJECT_ID (N'logs.userActivity'))
BEGIN
    CREATE INDEX IX_logs_userActivity_EventType_OccurredUtc ON logs.userActivity (eventType, occurredUtc);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_logs_userActivity_IpAddress_OccurredUtc' AND object_id = OBJECT_ID (N'logs.userActivity'))
BEGIN
    CREATE INDEX IX_logs_userActivity_IpAddress_OccurredUtc ON logs.userActivity (ipAddress, occurredUtc);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_logs_userActivity_CorrelationId' AND object_id = OBJECT_ID (N'logs.userActivity'))
BEGIN
    CREATE INDEX IX_logs_userActivity_CorrelationId ON logs.userActivity (correlationId);
END;
GO

-- -------------------------------------------------------------------------------------------
-- The audit trigger (templates/table.sql section 4). A DEFAULT fires on INSERT only, so this
-- trigger owns modifiedBy / modifiedDateUtc on UPDATE and stamps deletedBy / deletedDateUtc on
-- a soft delete. userActivityId is an IDENTITY column, so it cannot change and the join is sound.
-- -------------------------------------------------------------------------------------------
/***********************************************************************************************************************
ObjectName:   logs.trg_au_updt_userActivity
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Owns the modification and soft-delete audit columns on logs.userActivity. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc when isDeleted transitions 0 -> 1.

========================================================================================================================
Requirements and Key Dependencies:

logs.userActivity and its primary key userActivityId (IDENTITY, so it cannot be updated).

========================================================================================================================
Notes:

The actor is SESSION_CONTEXT (N'AppUser'), which the web application sets on every connection, falling back to ORIGINAL_LOGIN ().
An undelete leaves deleted* alone so the record of the delete survives. TRIGGER_NESTLEVEL guards against recursion if
RECURSIVE_TRIGGERS is ever switched on. SET NOCOUNT ON stays on so callers see their own row count once.

========================================================================================================================
Example Usage and Performance:

update logs.userActivity set modifiedBy = modifiedBy where userActivityId = 1;   -- audit columns follow automatically

One extra set-based UPDATE per statement touching four columns.

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER TRIGGER logs.trg_au_updt_userActivity
ON logs.userActivity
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
      FROM logs.userActivity AS t
      JOIN inserted AS i ON i.userActivityId = t.userActivityId
      JOIN deleted  AS d ON d.userActivityId = t.userActivityId;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Tamper resistance. scripts/permissions.sql grants applicationRole full DML on SCHEMA::logs so
-- the execution-logging chain works. This table is audit evidence, so the application role is
-- denied direct writes and may only append through logs.uspInsertUserActivityBatch, which reaches
-- the table by ownership chaining (dbo owns both). An object-level DENY outranks the schema GRANT.
-- -------------------------------------------------------------------------------------------
IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    DENY INSERT, UPDATE, DELETE ON logs.userActivity TO applicationRole;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Descriptions: the table, every column, and the trigger.
-- -------------------------------------------------------------------------------------------
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @Description = N'Audit trail of user interactions: sign-in events, page and API requests, searches, record changes, PII reveals and access denials. Used to investigate unusual activity and to reconstruct a user''s actions after a suspected breach. Append-only for the application: written only through logs.uspInsertUserActivityBatch.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'userActivityId'
    , @Description = N'Surrogate key (IDENTITY). No business meaning.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'occurredUtc'
    , @Description = N'UTC time of the interaction.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'appUserId'
    , @Description = N'Signed-in user, when known. Not a foreign key, so failed sign-ins for unknown user names can be recorded.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'userName'
    , @Description = N'User name entered or signed in with. Recorded even when it matches no account.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'sessionId'
    , @Description = N'Non-secret reference to the sign-in session: the first 16 hex characters of SHA-256 of auth.userSession.sessionToken, i.e. CONVERT (CHAR (16), HASHBYTES (''SHA2_256'', sessionToken), 2). Groups one session''s interactions without storing the token. Rows written before SMOG-LOG-HARDENING hold the token itself; those sessions ended at most 12 hours later.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'eventType'
    , @Description = N'LOGIN_PASSWORD_OK, LOGIN_PASSWORD_FAILED, LOGIN_LOCKED_OUT, OTP_SENT, OTP_VERIFIED, OTP_FAILED, LOGOUT, SESSION_ENDED, PAGE_VIEW, API_REQUEST, SEARCH, CREATE, UPDATE, STATUS_CHANGE, PII_REVEAL, ACCESS_DENIED, RATE_LIMITED, USER_ADMIN, ROLE_ADMIN, DELETE, PASSWORD_CHANGE, REQUEST; and the service events SERVICE_JOB, AUDIT_WRITER_STARTED, AUDIT_WRITER_STOPPED, AUDIT_HEARTBEAT and AUDIT_GAP.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'httpMethod'
    , @Description = N'HTTP method of the request.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'requestPath'
    , @Description = N'Request path without the query string.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'entityType'
    , @Description = N'Kind of record acted on, e.g. PERMIT, LICENSE, BOND.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'entityKey'
    , @Description = N'Identifier of the record acted on.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'statusCode'
    , @Description = N'HTTP response status code.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'durationMs'
    , @Description = N'Server time spent on the request, in milliseconds.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'ipAddress'
    , @Description = N'Effective client IP address (IPv4 or IPv6) after trusted request forwarding.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'proxyIpAddress'
    , @Description = N'IP address of the immediate proxy observed by the application before trusted forwarding. NULL when no proxy address was captured.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'userAgent'
    , @Description = N'Client user agent string, truncated to 400 characters.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'outcome'
    , @Description = N'SUCCESS, FAILURE or DENIED.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'details'
    , @Description = N'Short description of the action. Never holds passwords, codes or full SSNs.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'correlationId'
    , @Description = N'Request correlation id (W3C trace id). Shown to the user on error pages as a reference and written to the application log, so a support report, a log entry and this row can be matched.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'isDeleted'
    , @Description = N'Soft-delete flag. 1 = deleted, 0 = active. This database performs no hard deletes; all reads must filter isDeleted = 0.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'eventId'
    , @Description = N'Unique id the application gives the event when it happens. The insert procedure skips an event id already recorded, so a retried or replayed batch is not counted twice. NULL on rows written before SMOG-LOG-HARDENING.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'schemaVersion'
    , @Description = N'Version of the event layout. 3 adds proxyIpAddress. 2 introduced structured event fields. NULL = version 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'actorType'
    , @Description = N'USER (a signed-in or identified account), ANONYMOUS (no account, e.g. a failed sign-in for an unknown name) or SERVICE (a background job of the application). There is no impersonation, so the actor is also the effective identity.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'routeTemplate'
    , @Description = N'The operation that handled the request, as Controller/Action (e.g. Permits/RevealSsn), or the job name for a service event. Stable across record ids, unlike requestPath.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'reasonCode'
    , @Description = N'Stable code for why the outcome happened, e.g. WRONG_PASSWORD, UNKNOWN_USER, ROLE_NOT_PERMITTED, QUOTA_EXCEEDED, RATE_LIMIT, HTTP_404. Searchable without reading request content.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'disclosure'
    , @Description = N'What the response disclosed of a Social Security number: FULL (the whole value was sent), MASKED (last four digits only) or NONE (the request was refused). NULL when the response carries no SSN at all.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'resultCount'
    , @Description = N'Number of records the response returned (searches and grid pages), or for AUDIT_GAP the number of events lost and for AUDIT_HEARTBEAT the writer backlog.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'environmentName'
    , @Description = N'Hosting environment of the application that recorded the event (Production, Staging, Development).';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'hostName'
    , @Description = N'Machine name of the application instance that recorded the event.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'instanceId'
    , @Description = N'Random id of the application process that recorded the event, new at every start. With sequenceNumber it makes missing events detectable.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'sequenceNumber'
    , @Description = N'Position of the event in its instance''s stream, numbered 1, 2, 3 ... when the event is queued. A gap means events were queued but never recorded. logs.uspGetAuditHealth reports gaps.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'deletedBy'
    , @Description = N'Login or application user that soft-deleted the row. Stamped by trg_au_updt_userActivity when isDeleted transitions 0 -> 1. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'deletedDateUtc'
    , @Description = N'UTC timestamp of the soft delete. Stamped by trg_au_updt_userActivity on an isDeleted 0 -> 1 transition, with the same instant as modifiedDateUtc. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'createdBy'
    , @Description = N'Application user (SESSION_CONTEXT AppUser) or login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'createdDateUtc'
    , @Description = N'UTC timestamp of row insert.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'modifiedBy'
    , @Description = N'Application user or login that last modified the row. Maintained by trg_au_updt_userActivity; caller-overridable when a statement names the column explicitly.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'userActivity'
    , @ColumnName  = N'modifiedDateUtc'
    , @Description = N'UTC timestamp of last modification. Recomputed by trg_au_updt_userActivity on every UPDATE; a caller-supplied value is overwritten.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'TRIGGER'
    , @ObjectName  = N'trg_au_updt_userActivity'
    , @Description = N'Owns the modification and soft-delete audit columns on logs.userActivity. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc on an isDeleted 0 -> 1 transition.';
GO
