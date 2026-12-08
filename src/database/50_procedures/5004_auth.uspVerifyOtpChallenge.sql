SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   auth.uspVerifyOtpChallenge
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Checks a one-time code against its challenge and, when it matches, completes the sign-in.

========================================================================================================================
Requirements and Key Dependencies:

auth.otpChallenge, auth.appUser

logs.uspStartExecutionLogging, logs.uspRecordExecutionError and logs.ExecutionLog, installed by
00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Result codes: VERIFIED, INVALID (wrong code, attempts remain), LOCKED (too many wrong codes; the user must enter the
password again), EXPIRED, NOT_FOUND (unknown or already closed challenge). The row is locked while it is checked so
two concurrent submissions cannot both spend the same attempt.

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

exec auth.uspVerifyOtpChallenge @challengeToken = '00000000-0000-0000-0000-000000000000', @codeHash = 0x00;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-LOG-HARDENING
Description:	@KeyParameters no longer carries the challenge token.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE auth.uspVerifyOtpChallenge
      @challengeToken  UNIQUEIDENTIFIER
    , @codeHash        VARBINARY (32)
    , @maxAttempts     INT = 5
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 instrumentation. Boilerplate: copied verbatim from templates/procedure.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[auth].[uspVerifyOtpChallenge]')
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
    -- The challenge token is not logged: with the pending sign-in cookie it identifies a live sign-in attempt.
    SET @KeyParameters = CONCAT (N'MaxAttempts=', @maxAttempts);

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

        DECLARE @id         BIGINT
              , @userId     INT
              , @activeUserId INT
              , @passwordChanged DATETIME2 (3)
              , @storedHash VARBINARY (32)
              , @issued     DATETIME2 (3)
              , @expires    DATETIME2 (3)
              , @attempts   INT
              , @consumed   DATETIME2 (3)
              , @result     VARCHAR (20);

        SELECT @userId = c.appUserId
          FROM auth.otpChallenge AS c
         WHERE c.challengeToken = @challengeToken
           AND c.purposeCode    = 'SIGN_IN'
           AND c.isDeleted      = 0;

        -- Use the same lock order as issuance, password reset and session creation.
        SELECT @activeUserId = u.appUserId
             , @passwordChanged = u.passwordChangedUtc
          FROM auth.appUser AS u WITH (UPDLOCK, HOLDLOCK)
         WHERE u.appUserId = @userId
           AND u.isActive = 1
           AND u.isDeleted = 0;

        IF @activeUserId IS NOT NULL
        BEGIN
            SELECT @id         = c.otpChallengeId
                 , @storedHash = c.codeHash
                 , @issued     = c.createdDateUtc
                 , @expires    = c.expiresUtc
                 , @attempts   = c.attemptCount
                 , @consumed   = c.consumedUtc
              FROM auth.otpChallenge AS c WITH (UPDLOCK, HOLDLOCK)
             WHERE c.challengeToken = @challengeToken
               AND c.appUserId      = @activeUserId
               AND c.purposeCode    = 'SIGN_IN'
               AND c.isDeleted      = 0;
        END;

        DECLARE @now DATETIME2 (3) = SYSUTCDATETIME ();

        IF @id IS NULL OR @consumed IS NOT NULL OR @issued <= @passwordChanged
        BEGIN
            SET @result = 'NOT_FOUND';
        END
        ELSE IF @expires < @now
        BEGIN
            SET @result = 'EXPIRED';
            UPDATE auth.otpChallenge SET consumedUtc = @now, outcomeCode = 'EXPIRED' WHERE otpChallengeId = @id;
        END
        ELSE IF @storedHash = @codeHash
        BEGIN
            SET @result = 'VERIFIED';
            UPDATE auth.otpChallenge
               SET consumedUtc = @now, outcomeCode = 'VERIFIED', attemptCount = attemptCount + 1
             WHERE otpChallengeId = @id;

            UPDATE auth.appUser
               SET failedLoginCount = 0
                 , lockoutEndUtc    = NULL
                 , lastLoginUtc     = @now
             WHERE appUserId = @userId;
        END
        ELSE IF @attempts + 1 >= @maxAttempts
        BEGIN
            SET @result = 'LOCKED';
            UPDATE auth.otpChallenge
               SET consumedUtc = @now, outcomeCode = 'LOCKED', attemptCount = attemptCount + 1
             WHERE otpChallengeId = @id;
        END
        ELSE
        BEGIN
            SET @result = 'INVALID';
            UPDATE auth.otpChallenge SET attemptCount = attemptCount + 1 WHERE otpChallengeId = @id;
        END;

        SET @Comments = CONCAT (N'Result=', @result);

        SELECT @result AS resultCode
             , @userId AS appUserId
             , CASE WHEN @result = 'INVALID' THEN @maxAttempts - @attempts - 1 ELSE 0 END AS remainingAttempts;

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
    , @ObjectName  = N'uspVerifyOtpChallenge'
    , @Description = N'Checks a one-time code against its challenge and, when it matches, completes the sign-in.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON auth.uspVerifyOtpChallenge TO applicationRole;
END;
GO
