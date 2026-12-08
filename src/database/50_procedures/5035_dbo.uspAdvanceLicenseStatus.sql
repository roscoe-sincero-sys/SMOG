SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspAdvanceLicenseStatus
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Moves a license to its next workflow step, assigning the SL license number at Assign License # and recording the step in the workflow history.

========================================================================================================================
Requirements and Key Dependencies:

dbo.license, dbo.licenseStatus, dbo.identifierSequence, dbo.workflowEvent, auth.udfActorCan

logs.uspStartExecutionLogging, logs.uspRecordExecutionError and logs.ExecutionLog, installed by
00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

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

exec dbo.uspAdvanceLicenseStatus @licenseId = 1, @expectedStatusCode = 'REV';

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
Description:	Workflow steps need the update permission instead of edit.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspAdvanceLicenseStatus
      @licenseId           INT
    , @expectedStatusCode  VARCHAR (10)
    , @comment             NVARCHAR (1000) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 instrumentation. Boilerplate: copied verbatim from templates/procedure.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspAdvanceLicenseStatus]')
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
    SET @KeyParameters = CONCAT (N'LicenseId=', @licenseId, N', ExpectedStatus=', @expectedStatusCode);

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

        IF auth.udfActorCan ('licenses.update') = 0
        BEGIN
            ;THROW 50102, N'Your role does not permit workflow actions.', 1;
        END;

        DECLARE @sourceId INT = (SELECT sourceLicenseId FROM dbo.license WHERE licenseId = @licenseId AND isDeleted = 0);
        DECLARE @sourceCode VARCHAR (10), @sourceExpiration DATE, @sourceEnd DATE, @sourceReplacement INT;
        IF @sourceId IS NOT NULL
            SELECT @sourceCode = s.statusCode, @sourceExpiration = l.expirationDate,
                   @sourceEnd = l.actualEndDate, @sourceReplacement = l.replacedByLicenseId
              FROM dbo.license AS l WITH (UPDLOCK, HOLDLOCK)
              JOIN dbo.licenseStatus AS s ON s.licenseStatusId = l.licenseStatusId
             WHERE l.licenseId = @sourceId AND l.isDeleted = 0;

        DECLARE @currentCode  VARCHAR (10)
              , @currentOrder INT
              , @paused       BIT
              , @number       VARCHAR (20)
              , @nextId       INT
              , @nextCode     VARCHAR (10)
              , @nextApprover BIT
              , @newExpiration DATE;

        SELECT @currentCode  = s.statusCode
             , @currentOrder = s.sortOrder
             , @paused       = l.isPaused
             , @number       = l.licenseNumber
             , @newExpiration = l.expirationDate
          FROM dbo.license AS l WITH (UPDLOCK, HOLDLOCK)
          JOIN dbo.licenseStatus AS s ON s.licenseStatusId = l.licenseStatusId
         WHERE l.licenseId = @licenseId
           AND l.isDeleted = 0;

        IF @currentCode IS NULL
        BEGIN
            ;THROW 50100, N'License not found.', 1;
        END;

        IF @currentCode IS DISTINCT FROM @expectedStatusCode
        BEGIN
            ;THROW 50101, N'The license has moved to a different step since the page was loaded. Reload and try again.', 1;
        END;

        IF @paused = 1
        BEGIN
            ;THROW 50103, N'Restart the license workflow before advancing it.', 1;
        END;

        IF @currentCode IN ('ISS', 'DENIED', 'WITHDRAWN', 'EXPIRED')
        BEGIN
            ;THROW 50103, N'The license workflow is complete.', 1;
        END;

        SELECT TOP (1) @nextId = licenseStatusId, @nextCode = statusCode, @nextApprover = requiresApprover
          FROM dbo.licenseStatus
         WHERE sortOrder > @currentOrder AND statusCode NOT IN ('DENIED', 'WITHDRAWN', 'EXPIRED') AND isDeleted = 0
         ORDER BY sortOrder;

        IF @nextId IS NULL
        BEGIN
            ;THROW 50103, N'The license is already at the final workflow step.', 1;
        END;

        IF @nextApprover = 1 AND auth.udfActorCan ('approve') = 0
        BEGIN
            ;THROW 50102, N'This step is an MDE decision and requires an approver role.', 1;
        END;

        IF @nextCode = 'ASGN' AND @number IS NULL
        BEGIN

            -- Draw the next value of 'SL' from dbo.identifierSequence. HOLDLOCK makes the read-increment atomic, and the
            -- table is outside row-level security so every caller sees the same counter.
            DECLARE @seq INT;
            DECLARE @seqKey VARCHAR (20) = 'SL';

            IF NOT EXISTS (SELECT 1 FROM dbo.identifierSequence WITH (UPDLOCK, HOLDLOCK) WHERE sequenceKey = @seqKey AND isDeleted = 0)
            BEGIN
                INSERT dbo.identifierSequence (sequenceKey, lastValue) VALUES (@seqKey, (SELECT COALESCE (MAX (TRY_CAST (SUBSTRING (licenseNumber, 4, 10) AS INT)), 0) FROM dbo.license WHERE licenseNumber LIKE 'SL-%'));
            END;

            UPDATE dbo.identifierSequence
               SET @seq = lastValue = lastValue + 1
             WHERE sequenceKey = @seqKey
               AND isDeleted   = 0;

            SET @number = CONCAT ('SL-', RIGHT (CONCAT ('0000', @seq), 4));
        END;

        DECLARE @today DATE = CAST (SYSDATETIMEOFFSET () AT TIME ZONE 'Eastern Standard Time' AS DATE);
        IF @nextCode = 'ISS' AND @sourceId IS NOT NULL
           AND (@sourceCode IS NULL OR @sourceCode NOT IN ('ISS', 'EXPIRED') OR @sourceReplacement IS NOT NULL
                OR @newExpiration IS NULL OR @newExpiration <= @today OR @newExpiration <= @sourceExpiration)
        BEGIN
            ;THROW 50103, N'Choose a current predecessor and enter a later renewal expiration date before issuing.', 1;
        END;

        UPDATE dbo.license
           SET licenseStatusId = @nextId
             , licenseNumber   = @number
             , lastActionDate  = @today
         WHERE licenseId = @licenseId;

        INSERT dbo.workflowEvent (entityType, entityId, fromStatusCode, toStatusCode, actorAppUserId, comment)
        VALUES ('LICENSE', @licenseId, @currentCode, @nextCode, TRY_CAST (SESSION_CONTEXT (N'AppUserId') AS INT), @comment);

        EXEC auth.uspRecordRecentChange @entityType = 'LICENSE', @entityId = @licenseId;

        IF @nextCode = 'ISS' AND @sourceId IS NOT NULL
        BEGIN
            DECLARE @closedStatusId INT = (SELECT licenseStatusId FROM dbo.licenseStatus WHERE statusCode = 'EXPIRED' AND isDeleted = 0);
            DECLARE @sourceStart DATE = (SELECT MIN (CAST (occurredUtc AT TIME ZONE 'UTC' AT TIME ZONE 'Eastern Standard Time' AS DATE))
                                           FROM dbo.workflowEvent WHERE entityType = 'LICENSE' AND entityId = @sourceId
                                             AND actionCode = 'STEP' AND toStatusCode = 'ISS' AND fromStatusCode IS NOT NULL AND isDeleted = 0);
            UPDATE dbo.license
               SET licenseStatusId = @closedStatusId, replacedByLicenseId = @licenseId, lastActionDate = @today,
                   actualEndDate = GREATEST (@sourceStart, LEAST (COALESCE (@sourceEnd, @sourceExpiration), DATEADD (DAY, -1, @today)))
             WHERE licenseId = @sourceId;
            INSERT dbo.workflowEvent (entityType, entityId, fromStatusCode, toStatusCode, actionCode, actorAppUserId, comment)
            VALUES ('LICENSE', @sourceId, @sourceCode, 'EXPIRED', 'SUPERSEDE', TRY_CONVERT (INT, SESSION_CONTEXT (N'AppUserId')), N'Renewal issued.');
            EXEC auth.uspRecordRecentChange @entityType = 'LICENSE', @entityId = @sourceId;
        END;

        SET @Comments = CONCAT (N'License ', @licenseId, N' moved ', @currentCode, N' -> ', @nextCode);

        SELECT @nextCode AS statusCode, @number AS licenseNumber;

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
      @SchemaName  = N'dbo'
    , @ObjectType  = N'PROCEDURE'
    , @ObjectName  = N'uspAdvanceLicenseStatus'
    , @Description = N'Moves a license to its next workflow step, assigning the SL license number at Assign License # and recording the step in the workflow history.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspAdvanceLicenseStatus TO applicationRole;
END;
GO
