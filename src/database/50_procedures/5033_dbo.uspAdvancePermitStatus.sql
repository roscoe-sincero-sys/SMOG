SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspAdvancePermitStatus
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Moves a permit to its next workflow step, generating the fiscal-year permit number at FY ID Generation and recording the step in the workflow history.

========================================================================================================================
Requirements and Key Dependencies:

dbo.permit, dbo.permitStatus, dbo.identifierSequence, dbo.workflowEvent, auth.udfActorCan

logs.uspStartExecutionLogging, logs.uspRecordExecutionError and logs.ExecutionLog, installed by
00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

@expectedStatusCode is the step the user saw; a mismatch means someone else advanced the permit first (50101).
Permit numbers are <FY>-<type>-<nnnn>, e.g. 27-SP-0001, drawn from dbo.identifierSequence so that row-level security
cannot hide numbers already issued in other counties.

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

exec dbo.uspAdvancePermitStatus @permitId = 1, @expectedStatusCode = 'REV';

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
CREATE OR ALTER PROCEDURE dbo.uspAdvancePermitStatus
      @permitId            INT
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
                                                    , N'[dbo].[uspAdvancePermitStatus]')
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
    SET @KeyParameters = CONCAT (N'PermitId=', @permitId, N', ExpectedStatus=', @expectedStatusCode);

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

        IF auth.udfActorCan ('permits.update') = 0
        BEGIN
            ;THROW 50102, N'Your role does not permit workflow actions.', 1;
        END;

        DECLARE @sourceId INT = (SELECT sourcePermitId FROM dbo.permit WHERE permitId = @permitId AND isDeleted = 0);
        DECLARE @sourceCode VARCHAR (10), @sourceStart DATE, @sourceExpiration DATE, @sourceEnd DATE, @sourceReplacement INT;
        IF @sourceId IS NOT NULL
            SELECT @sourceCode = s.statusCode, @sourceStart = p.effectiveDate, @sourceExpiration = p.expirationDate,
                   @sourceEnd = p.actualEndDate, @sourceReplacement = p.replacedByPermitId
              FROM dbo.permit AS p WITH (UPDLOCK, HOLDLOCK)
              JOIN dbo.permitStatus AS s ON s.permitStatusId = p.permitStatusId
             WHERE p.permitId = @sourceId AND p.isDeleted = 0;

        DECLARE @currentCode  VARCHAR (10)
              , @currentOrder INT
              , @paused       BIT
              , @typeCode     CHAR (2)
              , @number       VARCHAR (20)
              , @nextId       INT
              , @nextCode     VARCHAR (10)
              , @nextApprover BIT
              , @applicationType VARCHAR (12)
              , @newExpiration DATE
              , @licenseId INT
              , @confirmedConsent BIT;

        SELECT @currentCode  = s.statusCode
             , @currentOrder = s.sortOrder
             , @paused       = p.isPaused
             , @typeCode     = p.permitTypeCode
             , @number       = p.permitNumber
             , @applicationType = p.applicationTypeCode
             , @newExpiration = p.expirationDate
             , @licenseId = p.licenseId
             , @confirmedConsent = p.transferConsentConfirmed
          FROM dbo.permit AS p WITH (UPDLOCK, HOLDLOCK)
          JOIN dbo.permitStatus AS s ON s.permitStatusId = p.permitStatusId
         WHERE p.permitId  = @permitId
           AND p.isDeleted = 0;

        IF @currentCode IS NULL
        BEGIN
            ;THROW 50100, N'Permit not found.', 1;
        END;

        IF @currentCode IS DISTINCT FROM @expectedStatusCode
        BEGIN
            ;THROW 50101, N'The permit has moved to a different step since the page was loaded. Reload and try again.', 1;
        END;

        IF @paused = 1
        BEGIN
            ;THROW 50103, N'Restart the permit workflow before advancing it.', 1;
        END;

        IF @currentCode IN ('ISS', 'DENIED', 'WITHDRAWN', 'EXPIRED', 'TERMINATED', 'REPLACED')
        BEGIN
            ;THROW 50103, N'The permit workflow is complete.', 1;
        END;

        SELECT TOP (1) @nextId = permitStatusId, @nextCode = statusCode, @nextApprover = requiresApprover
          FROM dbo.permitStatus
         WHERE sortOrder > @currentOrder AND statusCode NOT IN ('DENIED', 'WITHDRAWN', 'EXPIRED', 'TERMINATED', 'REPLACED') AND isDeleted = 0
         ORDER BY sortOrder;

        IF @nextId IS NULL
        BEGIN
            ;THROW 50103, N'The permit is already at the final workflow step.', 1;
        END;

        IF @nextApprover = 1 AND auth.udfActorCan ('approve') = 0
        BEGIN
            ;THROW 50102, N'This step is an MDE decision and requires an approver role.', 1;
        END;

        IF @nextCode = 'FYID' AND @number IS NULL
        BEGIN
            -- Maryland fiscal year runs July 1 to June 30 and is named for the year it ends in: FY27 starts 2026-07-01.
            DECLARE @fy CHAR (2) = RIGHT (CAST (YEAR (GETDATE ()) + CASE WHEN MONTH (GETDATE ()) >= 7 THEN 1 ELSE 0 END AS CHAR (4)), 2);

            -- Draw the next value of CONCAT (@typeCode, '-', @fy) from dbo.identifierSequence. HOLDLOCK makes the read-increment atomic, and the
            -- table is outside row-level security so every caller sees the same counter.
            DECLARE @seq INT;
            DECLARE @seqKey VARCHAR (20) = CONCAT (@typeCode, '-', @fy);

            IF NOT EXISTS (SELECT 1 FROM dbo.identifierSequence WITH (UPDLOCK, HOLDLOCK) WHERE sequenceKey = @seqKey AND isDeleted = 0)
            BEGIN
                INSERT dbo.identifierSequence (sequenceKey, lastValue) VALUES (@seqKey, 0);
            END;

            UPDATE dbo.identifierSequence
               SET @seq = lastValue = lastValue + 1
             WHERE sequenceKey = @seqKey
               AND isDeleted   = 0;

            SET @number = CONCAT (@fy, '-', @typeCode, '-', RIGHT (CONCAT ('0000', @seq), 4));
        END;

        DECLARE @advancedUtc DATETIME2 (3) = SYSUTCDATETIME ();
        DECLARE @today DATE = CAST (@advancedUtc AT TIME ZONE 'UTC' AT TIME ZONE 'Eastern Standard Time' AS DATE);
        IF @nextCode = 'ISS' AND @sourceId IS NOT NULL
        BEGIN
            IF @sourceCode IS NULL OR @sourceCode NOT IN ('ISS', 'EXPIRED') OR @sourceReplacement IS NOT NULL
               OR (@applicationType <> 'RENEWAL' AND (@sourceCode <> 'ISS' OR COALESCE (@sourceEnd, @sourceExpiration) < @today))
            BEGIN
                ;THROW 50103, N'The predecessor term is no longer available for this application.', 1;
            END;
            IF @applicationType = 'RENEWAL'
               AND (@newExpiration IS NULL OR @newExpiration <= @today
                    OR @newExpiration <= COALESCE (@sourceEnd, @sourceExpiration))
            BEGIN
                ;THROW 50103, N'Enter a renewal expiration date after today and the current term end before issuing.', 1;
            END;
            IF @applicationType = 'TRANSFER'
            BEGIN
                DECLARE @licenseRoot INT = (SELECT COALESCE (rootLicenseId, licenseId) FROM dbo.license WHERE licenseId = @licenseId);
                SET @licenseId = (SELECT TOP (1) l.licenseId FROM dbo.license AS l
                                  JOIN dbo.licenseStatus AS s ON s.licenseStatusId = l.licenseStatusId
                                 WHERE COALESCE (l.rootLicenseId, l.licenseId) = @licenseRoot AND l.isDeleted = 0
                                   AND l.replacedByLicenseId IS NULL AND s.statusCode = 'ISS'
                                   AND (l.expirationDate IS NULL OR l.expirationDate >= @today)
                                 ORDER BY l.licenseId DESC);
                IF @confirmedConsent = 0 OR @licenseId IS NULL
                BEGIN
                    ;THROW 50103, N'A transfer requires current licensee consent and an active receiving license.', 1;
                END;
            END;
        END;

        UPDATE dbo.permit
           SET permitStatusId = @nextId
             , permitNumber   = @number
             , effectiveDate  = CASE WHEN @nextCode = 'ISS' AND (@sourceId IS NOT NULL OR effectiveDate IS NULL) THEN @today ELSE effectiveDate END
             , licenseId = @licenseId
             , expirationDate = CASE WHEN @nextCode = 'ISS' AND @applicationType IN ('TRANSFER', 'MODIFICATION') THEN @sourceExpiration ELSE expirationDate END
             , actualEndDate = CASE WHEN @nextCode = 'ISS' AND @applicationType IN ('TRANSFER', 'MODIFICATION') THEN @sourceEnd ELSE actualEndDate END
         WHERE permitId = @permitId;

        INSERT dbo.workflowEvent (entityType, entityId, fromStatusCode, toStatusCode, actorAppUserId, comment, occurredUtc)
        VALUES ('PERMIT', @permitId, @currentCode, @nextCode, TRY_CAST (SESSION_CONTEXT (N'AppUserId') AS INT), @comment, @advancedUtc);

        EXEC auth.uspRecordRecentChange @entityType = 'PERMIT', @entityId = @permitId;

        IF @nextCode = 'ISS' AND @sourceId IS NOT NULL
        BEGIN
            DECLARE @supersededStatusId INT = (SELECT permitStatusId FROM dbo.permitStatus WHERE statusCode = 'REPLACED' AND isDeleted = 0);
            UPDATE dbo.permit
               SET permitStatusId = @supersededStatusId, replacedByPermitId = @permitId,
                   actualEndDate = CASE WHEN @applicationType = 'MODIFICATION' THEN @today
                                        ELSE GREATEST (@sourceStart, LEAST (COALESCE (@sourceEnd, @sourceExpiration), DATEADD (DAY, -1, @today))) END
             WHERE permitId = @sourceId;
            INSERT dbo.workflowEvent (entityType, entityId, fromStatusCode, toStatusCode, actionCode, actorAppUserId, comment, occurredUtc)
            VALUES ('PERMIT', @sourceId, @sourceCode, 'REPLACED', 'SUPERSEDE', TRY_CONVERT (INT, SESSION_CONTEXT (N'AppUserId')),
                    CASE @applicationType WHEN 'TRANSFER' THEN N'Transfer approved.' WHEN 'MODIFICATION' THEN N'Modification approved.'
                         ELSE N'Renewal issued.' END, @advancedUtc);
            EXEC auth.uspRecordRecentChange @entityType = 'PERMIT', @entityId = @sourceId;
        END;

        SET @Comments = CONCAT (N'Permit ', @permitId, N' moved ', @currentCode, N' -> ', @nextCode);

        SELECT @nextCode AS statusCode, @number AS permitNumber;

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
    , @ObjectName  = N'uspAdvancePermitStatus'
    , @Description = N'Moves a permit to its next workflow step, generating the fiscal-year permit number at FY ID Generation and recording the step in the workflow history.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspAdvancePermitStatus TO applicationRole;
END;
GO
