SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   auth.uspSetUserPassword
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Sets a user's password hash and clears any lockout.

========================================================================================================================
Requirements and Key Dependencies:

auth.appUser, auth.userSession, auth.udfActorCan, auth.udfRoleIsWithin

logs.uspStartExecutionLogging, logs.uspRecordExecutionError and logs.ExecutionLog, installed by
00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

The hash is computed by the application (PBKDF2-SHA256). It is never logged.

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

exec auth.uspSetUserPassword @appUserId = 2, @passwordHash = 'PBKDF2-SHA256$...';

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
Description:	Ends the user's other active sessions (auth.userSession); added @keepSessionToken.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC
Description:	Without manageRoles, refuses to set the password of a user whose role is broader than the caller's.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE auth.uspSetUserPassword
      @appUserId         INT
    , @passwordHash      VARCHAR (512)
    , @keepSessionToken  CHAR (32) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 instrumentation. Boilerplate: copied verbatim from templates/procedure.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[auth].[uspSetUserPassword]')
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
    SET @KeyParameters = CONCAT (N'AppUserId=', @appUserId);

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

        -- Allowed for user administrators, for users changing their own password, and for the bootstrap case of a
        -- new database in which no user has a password yet.
        IF auth.udfActorCan ('manageUsers') = 0
           AND @appUserId IS DISTINCT FROM TRY_CAST (SESSION_CONTEXT (N'AppUserId') AS INT)
           AND EXISTS (SELECT 1 FROM auth.appUser WHERE passwordHash IS NOT NULL AND isDeleted = 0)
        BEGIN
            ;THROW 50102, N'Your role does not permit setting this password.', 1;
        END;

        -- No escalation (SMOG-RBAC): without manageRoles, a user administrator may act only on users whose role is within
        -- their own. Otherwise someone who manages users could reset an administrator's password and sign in as them.
        DECLARE @actorId INT = TRY_CAST (SESSION_CONTEXT (N'AppUserId') AS INT);
        IF @actorId IS NOT NULL
           AND @appUserId IS DISTINCT FROM @actorId
           AND auth.udfActorCan ('manageRoles') = 0
           AND auth.udfRoleIsWithin ((SELECT roleId FROM auth.appUser WHERE appUserId = @appUserId AND isDeleted = 0),
                                     (SELECT roleId FROM auth.appUser WHERE appUserId = @actorId AND isDeleted = 0)) = 0
        BEGIN
            ;THROW 50102, N'This user''s role grants more than your own, so you cannot change their account.', 1;
        END;

        UPDATE auth.appUser
           SET passwordHash       = @passwordHash
             , passwordChangedUtc = SYSUTCDATETIME ()
             , failedLoginCount   = 0
             , lockoutEndUtc      = NULL
         WHERE appUserId = @appUserId
           AND isDeleted = 0;

        IF @@ROWCOUNT = 0
        BEGIN
            ;THROW 50100, N'User not found.', 1;
        END;

        -- A new password ends every other session of the user: whoever knew the old password is signed out. The caller's
        -- own session (@keepSessionToken) survives and the application rotates it straight afterwards.
        UPDATE auth.userSession
           SET endedUtc      = SYSUTCDATETIME ()
             , endReasonCode = 'PASSWORD_CHANGE'
         WHERE appUserId = @appUserId
           AND endedUtc IS NULL
           AND isDeleted = 0
           AND sessionToken IS DISTINCT FROM @keepSessionToken;

        SET @Comments = CONCAT (N'Password set; ', @@ROWCOUNT, N' session(s) ended.');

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
      @SchemaName  = N'auth'
    , @ObjectType  = N'PROCEDURE'
    , @ObjectName  = N'uspSetUserPassword'
    , @Description = N'Sets a user''s password hash and clears any lockout.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON auth.uspSetUserPassword TO applicationRole;
END;
GO
