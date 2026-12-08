SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   logs.uspInsertUserActivityBatch
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Appends a batch of user interaction events to the audit trail.

========================================================================================================================
Requirements and Key Dependencies:

logs.userActivity

logs.uspStartExecutionLogging, logs.uspRecordExecutionError and logs.ExecutionLog, installed by
00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

The web application buffers events and writes them in batches as a JSON array (the conventions take JSON payloads
rather than table-valued parameters). The payload is never logged, only its length. This procedure is the only write path
to logs.userActivity: applicationRole is denied INSERT, UPDATE and DELETE on the table itself.

Fully instrumented (rule 8): a logs.ExecutionLog row is opened before the transaction and closed after the commit, the
row is re-created in the CATCH if a caller's rollback destroyed it, and a bare ;THROW; re-raises the original error
number. The boilerplate is copied from templates/procedure.sql; only the parameters, @KeyParameters, the work between
the ===== banners and @Comments differ.

Errors this procedure raises itself use THROW with a number the application branches on:
50100 = record not found or not visible to the caller (row-level security), 50101 = the record changed since it was
read, 50102 = the caller's role does not permit the action, 50103 = business rule rejected the request.

The acting user is SESSION_CONTEXT (N'AppUserId'), set read-only by the web application on every connection.

========================================================================================================================
Example Usage and Performance:

exec logs.uspInsertUserActivityBatch @payload = N'[{"eventId":"2b1f0c1e-5d7a-4a43-9a5e-0d4b8f1d2c11","eventType":"PAGE_VIEW","requestPath":"/"}]';

Running the same call again records nothing: the event id is already present.

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-SEC-REVIEW
Description:	Records correlationId.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-LOG-HARDENING
Description:	Records the structured event fields (event id, schema version, actor type, route, reason code, disclosure,
				result count, environment, host, instance and sequence) and skips event ids already recorded.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		(none)
Description:	Records the optional proxy IP address alongside the effective client IP address.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE logs.uspInsertUserActivityBatch
      @payload NVARCHAR (MAX)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 instrumentation. Boilerplate: copied verbatim from templates/procedure.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[logs].[uspInsertUserActivityBatch]')
          , @StartTimeUtc   DATETIME2 (3)  = SYSUTCDATETIME ()
          , @EndTimeUtc     DATETIME2 (3)  = NULL
          , @ExecutionId    BIGINT         = NULL
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @Comments       NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'PayloadLength=', LEN (@payload));

    BEGIN TRY

        EXEC logs.uspStartExecutionLogging
              @ProcedureName          = @ProcName
            , @KeyParameters          = @KeyParameters
            , @StartDateUtc           = @StartTimeUtc
            , @ReCreatedAfterRollback = 0
            , @ExecutionLogId         = @ExecutionId OUTPUT;

        BEGIN TRANSACTION;

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        IF ISJSON (@payload, ARRAY) = 0
        BEGIN
            ;THROW 50000, N'@payload must be a JSON array of activity events.', 1;
        END;

        DECLARE @received INT, @recorded INT;

        -- An event already recorded (same eventId) is skipped, as is a second copy within the batch: the writer retries
        -- a batch whose acknowledgement was lost and replays spooled batches, and neither may count an event twice.
        WITH incoming AS (
            SELECT j.*
                 , ROW_NUMBER () OVER (PARTITION BY j.eventId ORDER BY j.sequenceNumber) AS copyNumber
              FROM OPENJSON (@payload)
                   WITH (eventId         UNIQUEIDENTIFIER '$.eventId'
                       , schemaVersion   TINYINT          '$.schemaVersion'
                       , occurredUtc     DATETIME2 (3)    '$.occurredUtc'
                       , appUserId       INT              '$.appUserId'
                       , userName        NVARCHAR (200)   '$.userName'
                       , actorType       VARCHAR (20)     '$.actorType'
                       , sessionId       VARCHAR (100)    '$.sessionId'
                       , eventType       VARCHAR (100)    '$.eventType'
                       , httpMethod      VARCHAR (20)     '$.httpMethod'
                       , requestPath     NVARCHAR (800)   '$.requestPath'
                       , routeTemplate   VARCHAR (200)    '$.routeTemplate'
                       , entityType      VARCHAR (60)     '$.entityType'
                       , entityKey       NVARCHAR (100)   '$.entityKey'
                       , statusCode      INT              '$.statusCode'
                       , durationMs      INT              '$.durationMs'
                       , ipAddress       VARCHAR (100)    '$.ipAddress'
                       , proxyIpAddress  VARCHAR (100)    '$.proxyIpAddress'
                       , userAgent       NVARCHAR (800)   '$.userAgent'
                       , outcome         VARCHAR (40)     '$.outcome'
                       , reasonCode      VARCHAR (80)     '$.reasonCode'
                       , disclosure      VARCHAR (20)     '$.disclosure'
                       , resultCount     INT              '$.resultCount'
                       , details         NVARCHAR (4000)  '$.details'
                       , correlationId   VARCHAR (128)    '$.correlationId'
                       , environmentName VARCHAR (40)     '$.environmentName'
                       , hostName        NVARCHAR (128)   '$.hostName'
                       , instanceId      VARCHAR (64)     '$.instanceId'
                       , sequenceNumber  BIGINT           '$.sequenceNumber') AS j
             WHERE j.eventType IS NOT NULL
        )
        INSERT logs.userActivity (eventId, schemaVersion, occurredUtc, appUserId, userName, actorType, sessionId, eventType,
                                  httpMethod, requestPath, routeTemplate, entityType, entityKey, statusCode, durationMs,
                                  ipAddress, proxyIpAddress, userAgent, outcome, reasonCode, disclosure, resultCount, details, correlationId,
                                  environmentName, hostName, instanceId, sequenceNumber)
        SELECT i.eventId
             , i.schemaVersion
             , COALESCE (i.occurredUtc, SYSUTCDATETIME ())
             , i.appUserId
             , LEFT (i.userName, 100)
             , CASE WHEN i.actorType IN ('USER', 'ANONYMOUS', 'SERVICE') THEN i.actorType END
             , LEFT (i.sessionId, 64)
             , LEFT (i.eventType, 40)
             , LEFT (i.httpMethod, 10)
             , LEFT (i.requestPath, 400)
             , LEFT (i.routeTemplate, 100)
             , LEFT (i.entityType, 30)
             , LEFT (i.entityKey, 50)
             , i.statusCode
             , i.durationMs
             , LEFT (i.ipAddress, 45)
             , LEFT (i.proxyIpAddress, 45)
             , LEFT (i.userAgent, 400)
             , LEFT (i.outcome, 20)
             , LEFT (i.reasonCode, 40)
             , CASE WHEN i.disclosure IN ('FULL', 'MASKED', 'NONE') THEN i.disclosure END
             , i.resultCount
             , LEFT (i.details, 2000)
             , LEFT (i.correlationId, 64)
             , LEFT (i.environmentName, 20)
             , LEFT (i.hostName, 64)
             , LEFT (i.instanceId, 32)
             , i.sequenceNumber
          FROM incoming AS i
         WHERE i.eventId IS NULL
            OR (    i.copyNumber = 1
                AND NOT EXISTS (SELECT 1
                                  FROM logs.userActivity AS a WITH (UPDLOCK, HOLDLOCK)
                                 WHERE a.eventId   = i.eventId
                                   AND a.isDeleted = 0));

        SET @recorded = @@ROWCOUNT;
        SET @received = (SELECT COUNT (*) FROM OPENJSON (@payload));

        SET @Comments = CONCAT (@recorded, N' activity event(s) recorded', IIF (@received > @recorded, CONCAT (N', ', @received - @recorded, N' duplicate or empty event(s) skipped'), N''), N'.');

        -- =========================================================================================
        -- ===== End of the procedure's own work. ===================================================
        -- =========================================================================================

        IF @@TRANCOUNT > 0
        BEGIN
            COMMIT TRANSACTION;
        END;

        SET @EndTimeUtc = SYSUTCDATETIME ();

        IF @ExecutionId IS NOT NULL
        BEGIN
            UPDATE logs.ExecutionLog
               SET EndDateUtc           = @EndTimeUtc
                 , ElapsedMilliseconds  = CAST (LEAST (DATEDIFF_BIG (MILLISECOND, @StartTimeUtc, @EndTimeUtc)
                                                     , CAST (2147483647 AS BIGINT)) AS INT)
                 , Successful           = 1
                 , Comments             = @Comments
                 , modifiedBy      = ORIGINAL_LOGIN ()
                 , modifiedDateUtc = @EndTimeUtc
             WHERE ExecutionLogId = @ExecutionId;
        END;

    END TRY
    BEGIN CATCH

        SELECT @ErrorNumber = ERROR_NUMBER ()
             , @ErrorProc   = ERROR_PROCEDURE ()
             , @ErrorLine   = ERROR_LINE ()
             , @ErrorMsg    = ERROR_MESSAGE ()
                            + N' (error '  + CAST (ERROR_NUMBER () AS NVARCHAR (11))
                            + N', line '   + CAST (ERROR_LINE ()   AS NVARCHAR (11)) + N')';

        IF XACT_STATE () <> 0
        BEGIN
            ROLLBACK TRANSACTION;
        END;

        BEGIN TRY
            IF @ExecutionId IS NULL
               OR NOT EXISTS (SELECT 1
                                FROM logs.ExecutionLog
                               WHERE ExecutionLogId = @ExecutionId)
            BEGIN
                EXEC logs.uspStartExecutionLogging
                      @ProcedureName          = @ProcName
                    , @KeyParameters          = @KeyParameters
                    , @StartDateUtc           = @StartTimeUtc
                    , @ReCreatedAfterRollback = 1
                    , @ExecutionLogId         = @ExecutionId OUTPUT;
            END;
        END TRY
        BEGIN CATCH
            SET @ExecutionId = NULL;
        END CATCH;

        EXEC logs.uspRecordExecutionError
              @ProcedureName   = @ProcName
            , @KeyParameters   = @KeyParameters
            , @ExecutionLogId  = @ExecutionId
            , @ErrorMessage    = @ErrorMsg
            , @ErrorProcedure  = @ErrorProc
            , @ErrorNumber     = @ErrorNumber
            , @ErrorLine       = @ErrorLine
            , @DynamicSql      = @DynamicSql
            , @ContextMessage  = @ContextMessage;

        ;THROW;

    END CATCH;

    RETURN 0;
END;
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'PROCEDURE'
    , @ObjectName  = N'uspInsertUserActivityBatch'
    , @Description = N'Appends a batch of user interaction events to the audit trail.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON logs.uspInsertUserActivityBatch TO applicationRole;
END;
GO
