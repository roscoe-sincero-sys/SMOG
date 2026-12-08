SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   auth.uspGetUserList
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Lists users with their role, status and assigned counties, for user administration.

========================================================================================================================
Requirements and Key Dependencies:

auth.appUser, auth.role, auth.roleCounty, dbo.county, auth.udfActorCan

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec auth.uspGetUserList;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC
Description:	Shows the jurisdiction of the user's role.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE auth.uspGetUserList
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[auth].[uspGetUserList]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = N'(none)';

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        IF auth.udfActorCan ('manageUsers') = 0
        BEGIN
            ;THROW 50102, N'Your role does not permit user administration.', 1;
        END;

        SELECT u.appUserId
             , u.userName
             , u.displayName
             , u.email
             , u.jobTitle
             , u.isActive
             , u.failedLoginCount
             , u.lockoutEndUtc
             , u.lastLoginUtc
             , CAST (CASE WHEN u.passwordHash IS NULL THEN 0 ELSE 1 END AS BIT) AS hasPassword
             , r.roleCode
             , r.roleName
             , CASE WHEN r.seesAllCounties = 1 THEN N'All counties'
                    ELSE (SELECT STRING_AGG (c.countyName, N', ') WITHIN GROUP (ORDER BY c.countyName)
                            FROM auth.roleCounty AS rc
                            JOIN dbo.county      AS c ON c.countyId = rc.countyId AND c.isDeleted = 0
                           WHERE rc.roleId = r.roleId AND rc.isDeleted = 0)
               END AS countyNames
          FROM auth.appUser AS u
          JOIN auth.role    AS r ON r.roleId = u.roleId AND r.isDeleted = 0
         WHERE u.isDeleted = 0
         ORDER BY u.displayName, u.appUserId;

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
    , @ObjectName  = N'uspGetUserList'
    , @Description = N'Lists users with their role, status and assigned counties, for user administration.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON auth.uspGetUserList TO applicationRole;
END;
GO
