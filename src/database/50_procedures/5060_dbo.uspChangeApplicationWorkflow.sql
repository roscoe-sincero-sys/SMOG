SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/*
ObjectName:   dbo.uspChangeApplicationWorkflow
Author:       SMOG development team
CreateDate:   2026-12-06
Description:  Pauses, restarts, withdraws or denies an application, recording the action in its workflow history.
Modification History:
    2026-12-06  Initial version.
*/
CREATE OR ALTER PROCEDURE dbo.uspChangeApplicationWorkflow
      @entityType         VARCHAR (10)
    , @entityId           INT
    , @action             VARCHAR (10)
    , @expectedStatusCode VARCHAR (10)
    , @expectedPaused     BIT
    , @reason             NVARCHAR (1000) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @procedureName NVARCHAR (300) = N'[dbo].[uspChangeApplicationWorkflow]',
            @keyParameters NVARCHAR (MAX) = CONCAT (N'EntityType=', @entityType, N', EntityId=', @entityId, N', Action=', @action),
            @startedUtc DATETIME2 (3) = SYSUTCDATETIME (),
            @executionId BIGINT;

    BEGIN TRY
        EXEC logs.uspStartExecutionLogging
              @ProcedureName = @procedureName
            , @KeyParameters = @keyParameters
            , @StartDateUtc = @startedUtc
            , @ReCreatedAfterRollback = 0
            , @ExecutionLogId = @executionId OUTPUT;

        DECLARE @updatePermission VARCHAR (30) = CASE @entityType
                                                       WHEN 'PERMIT' THEN 'permits.update'
                                                       WHEN 'LICENSE' THEN 'licenses.update' END;
        IF @updatePermission IS NULL OR @action IS NULL OR @action NOT IN ('PAUSE', 'RESTART', 'WITHDRAW', 'DENY')
        BEGIN
            ;THROW 50103, N'Choose a valid application workflow action.', 1;
        END;
        IF auth.udfActorCan (@updatePermission) = 0
           OR (@action = 'DENY' AND auth.udfActorCan ('approve') = 0)
        BEGIN
            ;THROW 50102, N'Your role does not permit this workflow action.', 1;
        END;

        SET @reason = CASE WHEN @action IN ('PAUSE', 'DENY') THEN NULLIF (TRIM (@reason), N'') END;
        IF @action = 'PAUSE' AND @reason IS NULL
        BEGIN
            ;THROW 50103, N'Enter a reason for pausing the application.', 1;
        END;

        BEGIN TRANSACTION;

        DECLARE @statusCode VARCHAR (10), @paused BIT, @nextStatusId INT,
                @sourcePermitId INT, @applicationType VARCHAR (12), @sourceCode VARCHAR (10), @sourceEndDate DATE;
        IF @entityType = 'PERMIT'
        BEGIN
            SELECT @sourcePermitId = sourcePermitId, @applicationType = applicationTypeCode
              FROM dbo.permit WHERE permitId = @entityId AND isDeleted = 0;
            IF @sourcePermitId IS NOT NULL
                SELECT @sourceCode = s.statusCode, @sourceEndDate = COALESCE (p.actualEndDate, p.expirationDate)
                  FROM dbo.permit AS p WITH (UPDLOCK, HOLDLOCK)
                  JOIN dbo.permitStatus AS s ON s.permitStatusId = p.permitStatusId
                 WHERE p.permitId = @sourcePermitId AND p.isDeleted = 0 AND p.replacedByPermitId IS NULL;
            SELECT @statusCode = s.statusCode, @paused = p.isPaused
              FROM dbo.permit AS p WITH (UPDLOCK, HOLDLOCK)
              JOIN dbo.permitStatus AS s ON s.permitStatusId = p.permitStatusId
             WHERE p.permitId = @entityId AND p.isDeleted = 0;
        END
        ELSE
        BEGIN
            SELECT @statusCode = s.statusCode, @paused = l.isPaused
              FROM dbo.license AS l WITH (UPDLOCK, HOLDLOCK)
              JOIN dbo.licenseStatus AS s ON s.licenseStatusId = l.licenseStatusId
             WHERE l.licenseId = @entityId AND l.isDeleted = 0;
        END;

        IF @statusCode IS NULL
        BEGIN
            ;THROW 50100, N'Application not found.', 1;
        END;
        IF @statusCode IS DISTINCT FROM @expectedStatusCode OR @paused IS DISTINCT FROM @expectedPaused
        BEGIN
            ;THROW 50101, N'The workflow changed since the page was opened. Reload and try again.', 1;
        END;
        IF @statusCode IN ('ISS', 'DENIED', 'WITHDRAWN', 'EXPIRED', 'TERMINATED', 'REPLACED')
        BEGIN
            ;THROW 50103, N'Only applications in progress can be changed.', 1;
        END;
        IF (@action = 'PAUSE' AND @paused = 1) OR (@action = 'RESTART' AND @paused = 0)
        BEGIN
            ;THROW 50103, N'This action is unavailable in the current pause state.', 1;
        END;

        DECLARE @terminalStatus VARCHAR (10) = CASE @action WHEN 'DENY' THEN 'DENIED' WHEN 'WITHDRAW' THEN 'WITHDRAWN' END;
        IF @terminalStatus IS NOT NULL
        BEGIN
            IF @entityType = 'PERMIT'
                SELECT @nextStatusId = permitStatusId FROM dbo.permitStatus WHERE statusCode = @terminalStatus AND isDeleted = 0;
            ELSE
                SELECT @nextStatusId = licenseStatusId FROM dbo.licenseStatus WHERE statusCode = @terminalStatus AND isDeleted = 0;

            IF @nextStatusId IS NULL
            BEGIN
                ;THROW 50103, N'The selected application outcome is unavailable.', 1;
            END;
        END;

        IF @entityType = 'PERMIT'
        BEGIN
            UPDATE dbo.permit
               SET permitStatusId = COALESCE (@nextStatusId, permitStatusId),
                   isPaused = IIF (@action = 'PAUSE', 1, 0)
             WHERE permitId = @entityId;
        END
        ELSE
        BEGIN
            UPDATE dbo.license
               SET licenseStatusId = COALESCE (@nextStatusId, licenseStatusId),
                   isPaused = IIF (@action = 'PAUSE', 1, 0),
                   lastActionDate = CAST (SYSDATETIMEOFFSET () AT TIME ZONE 'Eastern Standard Time' AS DATE)
             WHERE licenseId = @entityId;
        END;

        INSERT dbo.workflowEvent (entityType, entityId, fromStatusCode, toStatusCode, actionCode, actorAppUserId, comment)
        VALUES (@entityType, @entityId, @statusCode, COALESCE (@terminalStatus, @statusCode),
                CASE WHEN @terminalStatus IS NOT NULL THEN 'STOP' ELSE @action END,
                TRY_CONVERT (INT, SESSION_CONTEXT (N'AppUserId')), @reason);

        EXEC auth.uspRecordRecentChange @entityType = @entityType, @entityId = @entityId;

        IF @terminalStatus IS NOT NULL AND @applicationType = 'RENEWAL' AND @sourceCode = 'ISS'
           AND @sourceEndDate < CAST (SYSDATETIMEOFFSET () AT TIME ZONE 'Eastern Standard Time' AS DATE)
        BEGIN
            UPDATE dbo.permit
               SET permitStatusId = (SELECT permitStatusId FROM dbo.permitStatus WHERE statusCode = 'EXPIRED' AND isDeleted = 0),
                   actualEndDate = @sourceEndDate
             WHERE permitId = @sourcePermitId;
            INSERT dbo.workflowEvent (entityType, entityId, fromStatusCode, toStatusCode, actionCode, actorAppUserId, comment)
            VALUES ('PERMIT', @sourcePermitId, 'ISS', 'EXPIRED', 'EXPIRE', TRY_CONVERT (INT, SESSION_CONTEXT (N'AppUserId')),
                    N'The permit term had lapsed when the renewal application closed.');
            EXEC auth.uspRecordRecentChange @entityType = 'PERMIT', @entityId = @sourcePermitId;
        END;

        COMMIT TRANSACTION;

        UPDATE logs.ExecutionLog
           SET EndDateUtc = SYSUTCDATETIME (), ElapsedMilliseconds = DATEDIFF (MILLISECOND, @startedUtc, SYSUTCDATETIME ()),
               Successful = 1, modifiedBy = ORIGINAL_LOGIN (), modifiedDateUtc = SYSUTCDATETIME ()
         WHERE ExecutionLogId = @executionId;
    END TRY
    BEGIN CATCH
        DECLARE @errorNumber INT = ERROR_NUMBER (), @errorLine INT = ERROR_LINE (), @errorMessage NVARCHAR (MAX) = ERROR_MESSAGE ();
        IF XACT_STATE () <> 0 ROLLBACK TRANSACTION;

        EXEC logs.uspRecordExecutionError
              @ProcedureName = @procedureName
            , @KeyParameters = @keyParameters
            , @ExecutionLogId = @executionId
            , @ErrorMessage = @errorMessage
            , @ErrorNumber = @errorNumber
            , @ErrorLine = @errorLine;
        ;THROW;
    END CATCH;
END;
GO

EXEC util.uspSetObjectDescription
      @SchemaName = N'dbo'
    , @ObjectType = N'PROCEDURE'
    , @ObjectName = N'uspChangeApplicationWorkflow'
    , @Description = N'Changes an application pause state or records a withdrawal or denial in workflow history.';
GO

GRANT EXECUTE ON dbo.uspChangeApplicationWorkflow TO applicationRole;
GO
