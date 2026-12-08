SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   logs.uspGetUserActivityPage
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

One page of the user activity audit trail, filtered by time window, user, event type, outcome and IP address, newest first.

========================================================================================================================
Requirements and Key Dependencies:

logs.userActivity, auth.udfActorCan

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

The user name filter is an exact match chosen from the audit grid, so it is an identifier rather than free text;
it is still left out of @KeyParameters.

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec logs.uspGetUserActivityPage;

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
Description:	Returns correlationId and filters on @correlationId.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-LOG-HARDENING
Description:	Returns the structured event fields (event id, actor type, route, reason code, disclosure, result count, host).

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		(none)
Description:	Returns the proxy IP address alongside the effective client IP address.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE logs.uspGetUserActivityPage
      @fromUtc        DATETIME2 (3)  = NULL
    , @toUtc          DATETIME2 (3)  = NULL
    , @userName       NVARCHAR (100) = NULL
    , @eventType      VARCHAR (40)   = NULL
    , @outcome        VARCHAR (20)   = NULL
    , @ipAddress      VARCHAR (45)   = NULL
    , @pageNumber     INT            = 1
    , @pageSize       INT            = 50
    , @correlationId  VARCHAR (64)   = NULL
    , @proxyIpAddress VARCHAR (45)   = NULL
    , @actorType      VARCHAR (20)   = NULL
    , @disclosure     VARCHAR (20)   = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[logs].[uspGetUserActivityPage]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'FromUtc=', @fromUtc, N', ToUtc=', @toUtc, N', EventType=', @eventType, N', Outcome=', @outcome, N', PageNumber=', @pageNumber, N', PageSize=', @pageSize);

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        IF auth.udfActorCan ('viewAudit') = 0
        BEGIN
            ;THROW 50102, N'Your role does not permit viewing the audit log.', 1;
        END;

        IF @pageNumber < 1 OR @pageSize NOT BETWEEN 1 AND 500
        BEGIN
            ;THROW 50000, N'@pageNumber must be 1 or greater and @pageSize between 1 and 500.', 1;
        END;

        SELECT a.userActivityId
             , a.occurredUtc
             , a.appUserId
             , a.userName
             , a.sessionId
             , a.eventType
             , a.httpMethod
             , a.requestPath
             , a.entityType
             , a.entityKey
             , a.statusCode
             , a.durationMs
             , a.ipAddress
             , a.proxyIpAddress
             , a.userAgent
             , a.outcome
             , a.details
             , a.correlationId
             , a.eventId
             , a.actorType
             , a.routeTemplate
             , a.reasonCode
             , a.disclosure
             , a.resultCount
             , a.hostName
             , COUNT (*) OVER () AS totalCount
          FROM logs.userActivity AS a
         WHERE a.isDeleted = 0
           AND (@fromUtc   IS NULL OR a.occurredUtc >= @fromUtc)
           AND (@toUtc     IS NULL OR a.occurredUtc <  @toUtc)
           AND (@userName  IS NULL OR a.userName = @userName)
           AND (@eventType IS NULL OR a.eventType = @eventType)
           AND (@outcome   IS NULL OR a.outcome = @outcome)
           AND (@ipAddress IS NULL OR a.ipAddress = @ipAddress)
           AND (@correlationId IS NULL OR a.correlationId = @correlationId)
           AND (@proxyIpAddress IS NULL OR a.proxyIpAddress = @proxyIpAddress)
           AND (@actorType IS NULL OR a.actorType = @actorType)
           AND (@disclosure IS NULL OR a.disclosure = @disclosure)
         ORDER BY a.occurredUtc DESC, a.userActivityId DESC
        OFFSET (@pageNumber - 1) * @pageSize ROWS
         FETCH NEXT @pageSize ROWS ONLY;

        -- =========================================================================================
        -- ===== End of the procedure's own work. ===================================================
        -- =========================================================================================

    END TRY
    BEGIN CATCH

        SELECT @ErrorNumber = ERROR_NUMBER ()
             , @ErrorProc   = ERROR_PROCEDURE ()
             , @ErrorLine   = ERROR_LINE ()
             , @ErrorMsg    = ERROR_MESSAGE ()
                            + N' (error '  + CAST (ERROR_NUMBER () AS NVARCHAR (11))
                            + N', line '   + CAST (ERROR_LINE ()   AS NVARCHAR (11)) + N')';

        EXEC logs.uspRecordExecutionError
              @ProcedureName   = @ProcName
            , @KeyParameters   = @KeyParameters
            , @ExecutionLogId  = NULL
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
    , @ObjectName  = N'uspGetUserActivityPage'
    , @Description = N'One page of the audit trail, filtered by time, user, event type, outcome, IP addresses, reference, actor type or SSN disclosure, newest first.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON logs.uspGetUserActivityPage TO applicationRole;
END;
GO
