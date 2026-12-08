SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspGetWorkflowHistory
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Workflow history of one permit or license, newest first.

========================================================================================================================
Requirements and Key Dependencies:

dbo.vwWorkflowEvent, dbo.vwPermit, auth.appUser

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspGetWorkflowHistory;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspGetWorkflowHistory
      @entityType  VARCHAR (10)
    , @entityId    INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspGetWorkflowHistory]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'EntityType=', @entityType, N', EntityId=', @entityId);

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        DECLARE @module VARCHAR (10) = CASE @entityType WHEN 'PERMIT' THEN 'permits' WHEN 'LICENSE' THEN 'licenses' END;
        IF @module IS NULL
        BEGIN
            ;THROW 50000, N'@entityType must be PERMIT or LICENSE.', 1;
        END;

        IF auth.udfActorCan ('read') = 0 OR auth.udfActorCan (@module) = 0
        BEGIN
            ;THROW 50102, N'Your role does not permit opening this application history.', 1;
        END;

        IF (@entityType = 'PERMIT' AND NOT EXISTS (SELECT 1 FROM dbo.vwPermit WHERE permitId = @entityId))
           OR (@entityType = 'LICENSE' AND NOT EXISTS (SELECT 1 FROM dbo.vwLicense WHERE licenseId = @entityId))
        BEGIN
            ;THROW 50100, N'Application not found.', 1;
        END;

        SELECT e.workflowEventId
             , e.actionCode
             , e.fromStatusCode
             , e.toStatusCode
             , u.displayName AS actorName
             , e.comment
             , e.occurredUtc
          FROM dbo.vwWorkflowEvent AS e
          LEFT JOIN auth.appUser   AS u ON u.appUserId = e.actorAppUserId
         WHERE e.entityType = @entityType
           AND e.entityId   = @entityId
         ORDER BY e.occurredUtc DESC, e.workflowEventId DESC;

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
      @SchemaName  = N'dbo'
    , @ObjectType  = N'PROCEDURE'
    , @ObjectName  = N'uspGetWorkflowHistory'
    , @Description = N'Workflow history of one permit or license, newest first.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspGetWorkflowHistory TO applicationRole;
END;
GO
