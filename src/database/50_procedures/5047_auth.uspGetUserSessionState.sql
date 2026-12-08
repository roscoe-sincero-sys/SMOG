SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   auth.uspGetUserSessionState
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Reports whether a session may still be used: ACTIVE, ENDED, EXPIRED (past the absolute lifetime) or USER_INACTIVE. No row means the session is unknown.

========================================================================================================================
Requirements and Key Dependencies:

auth.userSession, auth.appUser

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Called on every authenticated request, before the user is in session context, so it is a read with no writes. The
idle timeout is the authentication cookie's sliding expiry; this procedure adds the absolute lifetime and server-side
revocation.

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec auth.uspGetUserSessionState @sessionToken = '0123456789ABCDEF0123456789ABCDEF';

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE auth.uspGetUserSessionState
      @sessionToken              CHAR (32)
    , @absoluteLifetimeMinutes   INT = 720
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[auth].[uspGetUserSessionState]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'AbsoluteLifetimeMinutes=', @absoluteLifetimeMinutes);

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        SELECT CASE WHEN s.endedUtc IS NOT NULL                                                    THEN 'ENDED'
                    WHEN u.appUserId IS NULL OR u.isActive = 0                                     THEN 'USER_INACTIVE'
                    WHEN s.startedUtc < DATEADD (MINUTE, -@absoluteLifetimeMinutes, SYSUTCDATETIME ()) THEN 'EXPIRED'
                    ELSE 'ACTIVE'
               END AS sessionState
             , s.appUserId
             , s.endReasonCode
          FROM auth.userSession AS s
          LEFT JOIN auth.appUser AS u ON u.appUserId = s.appUserId AND u.isDeleted = 0
         WHERE s.sessionToken = @sessionToken
           AND s.isDeleted    = 0;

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
      @SchemaName  = N'auth'
    , @ObjectType  = N'PROCEDURE'
    , @ObjectName  = N'uspGetUserSessionState'
    , @Description = N'Reports whether a session may still be used: ACTIVE, ENDED, EXPIRED (past the absolute lifetime) or USER_INACTIVE. No row means the session is unknown.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON auth.uspGetUserSessionState TO applicationRole;
END;
GO
