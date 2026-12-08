SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   auth.uspCompletePasswordReset
Author:       SMOG development team
CreateDate:   2026-12-05
========================================================================================================================
Description:

Redeems a password reset challenge, replaces the password and ends the account's sessions in one transaction.

========================================================================================================================
Requirements and Key Dependencies:

auth.otpChallenge, auth.appUser, auth.userSession, logs.ExecutionLog, logs.uspStartExecutionLogging,
logs.uspRecordExecutionError.

========================================================================================================================
Notes:

Only PASSWORD_RESET challenges issued for the current password and recovery address are eligible. The account row
serializes concurrent redemptions and session starts. The code hash, password hash and challenge token are never logged.
Result codes are RESET, INVALID, LOCKED and UNAVAILABLE. Only RESET returns the address for the password change notice.

========================================================================================================================
Example Usage and Performance:

exec auth.uspCompletePasswordReset @challengeToken = '00000000-0000-0000-0000-000000000000',
    @codeHash = 0x00, @passwordHash = 'application-generated hash';

========================================================================================================================
Modification History:

Date:       2026-12-05
Author:     SMOG development team
Description: Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE auth.uspCompletePasswordReset
      @challengeToken UNIQUEIDENTIFIER
    , @codeHash       VARBINARY (32)
    , @passwordHash   VARCHAR (512)
    , @maxAttempts    INT = 5
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 instrumentation. Boilerplate: copied verbatim from templates/procedure.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[auth].[uspCompletePasswordReset]')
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

        DECLARE @userId           INT
              , @userName         NVARCHAR (100)
              , @displayName      NVARCHAR (200)
              , @email            NVARCHAR (256)
              , @passwordChanged  DATETIME2 (3)
              , @id               BIGINT
              , @storedHash       VARBINARY (32)
              , @storedEmailHash  BINARY (32)
              , @issued           DATETIME2 (3)
              , @expires          DATETIME2 (3)
              , @consumed         DATETIME2 (3)
              , @attempts         INT
              , @result           VARCHAR (20) = 'UNAVAILABLE';

        SELECT @userId = c.appUserId
          FROM auth.otpChallenge AS c
         WHERE c.challengeToken = @challengeToken
           AND c.purposeCode    = 'PASSWORD_RESET'
           AND c.isDeleted      = 0;

        SELECT @userName        = u.userName
             , @displayName     = u.displayName
             , @email           = u.email
             , @passwordChanged = u.passwordChangedUtc
          FROM auth.appUser AS u WITH (UPDLOCK, HOLDLOCK)
         WHERE u.appUserId = @userId
           AND u.isActive = 1
           AND u.isDeleted = 0
           AND u.passwordHash IS NOT NULL;

        IF @userName IS NOT NULL
        BEGIN
            SELECT @id              = c.otpChallengeId
                 , @storedHash      = c.codeHash
                 , @storedEmailHash = c.recoveryEmailHash
                 , @issued          = c.createdDateUtc
                 , @expires         = c.expiresUtc
                 , @consumed        = c.consumedUtc
                 , @attempts        = c.attemptCount
              FROM auth.otpChallenge AS c WITH (UPDLOCK, HOLDLOCK)
             WHERE c.challengeToken = @challengeToken
               AND c.appUserId      = @userId
               AND c.purposeCode    = 'PASSWORD_RESET'
               AND c.isDeleted      = 0;
        END;

        DECLARE @now DATETIME2 (3) = SYSUTCDATETIME ();

        IF @id IS NOT NULL AND @consumed IS NULL AND @expires > @now AND @attempts < @maxAttempts
           AND (@passwordChanged IS NULL OR @issued > @passwordChanged)
           AND @storedEmailHash = HASHBYTES ('SHA2_256', @email)
        BEGIN
            IF @storedHash = @codeHash
            BEGIN
                UPDATE auth.appUser
                   SET passwordHash       = @passwordHash
                     , passwordChangedUtc = @now
                     , failedLoginCount   = 0
                     , lockoutEndUtc      = NULL
                 WHERE appUserId = @userId;

                UPDATE auth.userSession
                   SET endedUtc      = @now
                     , endReasonCode = 'PASSWORD_CHANGE'
                 WHERE appUserId = @userId
                   AND endedUtc IS NULL
                   AND isDeleted = 0;

                SET @result = 'RESET';
            END
            ELSE
            BEGIN
                SET @result = CASE WHEN @attempts + 1 >= @maxAttempts THEN 'LOCKED' ELSE 'INVALID' END;
            END;

            UPDATE auth.otpChallenge
               SET attemptCount = attemptCount + 1
                 , consumedUtc  = CASE WHEN @result IN ('RESET', 'LOCKED') THEN @now END
                 , outcomeCode  = CASE @result WHEN 'RESET' THEN 'VERIFIED' WHEN 'LOCKED' THEN 'LOCKED' END
             WHERE otpChallengeId = @id;
        END;

        SET @Comments = CONCAT (N'Result=', @result);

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

        SELECT @result AS resultCode
             , @userId AS appUserId
             , @userName AS userName
             , CASE WHEN @result = 'RESET' THEN @email END AS email
             , CASE WHEN @result = 'RESET' THEN @displayName END AS displayName;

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
    , @ObjectName  = N'uspCompletePasswordReset'
    , @Description = N'Validates and consumes a password reset challenge, sets the new password, and ends existing sessions in one transaction.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON auth.uspCompletePasswordReset TO applicationRole;
END;
GO
