SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   auth.uspCreateOtpChallenge
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Opens a one-time-code challenge for sign-in or password reset. A new sign-in code closes earlier sign-in challenges.

========================================================================================================================
Requirements and Key Dependencies:

auth.appUser, auth.otpChallenge

logs.uspStartExecutionLogging, logs.uspRecordExecutionError and logs.ExecutionLog, installed by
00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

The application generates the challenge token (a random GUID) so it can bind the code hash to it before the row exists.
The code hash is never logged. A password reset challenge is bound to the current registered email and its own
request. At most @maxPerHour challenges are opened per user and purpose per rolling hour.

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

exec auth.uspCreateOtpChallenge @challengeToken = '00000000-0000-0000-0000-000000000001', @appUserId = 1, @codeHash = 0x00, @expiresUtc = '2026-12-04 12:05';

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
Description:	Added @maxPerHour: refuses (50103) once a user has been sent that many codes in the last hour.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE auth.uspCreateOtpChallenge
      @challengeToken  UNIQUEIDENTIFIER
    , @appUserId       INT
    , @codeHash        VARBINARY (32)
    , @expiresUtc      DATETIME2 (3)
    , @ipAddress       VARCHAR (45) = NULL
    , @maxPerHour      INT          = 10
    , @purposeCode     VARCHAR (20) = 'SIGN_IN'
    , @expectedPasswordHash VARCHAR (512) = NULL
    , @expectedEmail   NVARCHAR (256) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 instrumentation. Boilerplate: copied verbatim from templates/procedure.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[auth].[uspCreateOtpChallenge]')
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
    SET @KeyParameters = CONCAT (N'AppUserId=', @appUserId, N', MaxPerHour=', @maxPerHour);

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

        DECLARE @recoveryEmailHash BINARY (32) = CASE WHEN @purposeCode = 'PASSWORD_RESET'
                                                     THEN HASHBYTES ('SHA2_256', @expectedEmail) END;

        -- Serialize issuance and password replacement for this account. Send only when the account still matches
        -- the snapshot used by the caller.
        IF NOT EXISTS (SELECT 1
                         FROM auth.appUser AS u WITH (UPDLOCK, HOLDLOCK)
                        WHERE u.appUserId = @appUserId
                          AND u.isDeleted = 0
                          AND u.isActive = 1
                          AND u.passwordHash IS NOT NULL
                          AND (@expectedPasswordHash IS NULL OR
                               CONVERT (VARBINARY (512), u.passwordHash) = CONVERT (VARBINARY (512), @expectedPasswordHash))
                          AND (@purposeCode = 'SIGN_IN' OR
                               (@purposeCode = 'PASSWORD_RESET' AND HASHBYTES ('SHA2_256', u.email) = @recoveryEmailHash)))
        BEGIN
            ;THROW 50102, N'The account is no longer eligible for this code.', 1;
        END;

        DECLARE @now DATETIME2 (3) = SYSUTCDATETIME ();

        -- Limit mail volume and code guesses for each purpose, across all source addresses.
        IF (SELECT COUNT (*)
              FROM auth.otpChallenge
             WHERE appUserId      = @appUserId
               AND purposeCode    = @purposeCode
               AND createdDateUtc >= DATEADD (HOUR, -1, @now)
               AND isDeleted      = 0) >= @maxPerHour
        BEGIN
            ;THROW 50103, N'Too many codes have been requested for this account. Wait an hour and try again, or contact an administrator.', 1;
        END;

        IF @purposeCode = 'SIGN_IN'
        BEGIN
            UPDATE auth.otpChallenge
               SET consumedUtc = @now
                 , outcomeCode = 'SUPERSEDED'
             WHERE appUserId   = @appUserId
               AND purposeCode = 'SIGN_IN'
               AND consumedUtc IS NULL
               AND isDeleted   = 0;
        END;

        INSERT auth.otpChallenge (challengeToken, appUserId, codeHash, expiresUtc, ipAddress, purposeCode, recoveryEmailHash)
        VALUES (@challengeToken, @appUserId, @codeHash, @expiresUtc, @ipAddress, @purposeCode, @recoveryEmailHash);

        SET @Comments = N'Challenge opened.';

        SELECT @challengeToken AS challengeToken;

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
    , @ObjectName  = N'uspCreateOtpChallenge'
    , @Description = N'Opens a one-time-code challenge subject to a per-user, per-purpose limit. A new sign-in challenge closes earlier sign-in challenges.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON auth.uspCreateOtpChallenge TO applicationRole;
END;
GO
