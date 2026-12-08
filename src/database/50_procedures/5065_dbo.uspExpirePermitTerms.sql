SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/*
ObjectName:   dbo.uspExpirePermitTerms
Author:       SMOG development team
CreateDate:   2026-12-06
Description:  Expires qualifying permit terms without a renewal in progress.
Modification History:
    2026-12-06  Initial version.
*/
CREATE OR ALTER PROCEDURE dbo.uspExpirePermitTerms
WITH EXECUTE AS OWNER
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF SESSION_CONTEXT (N'AppUserId') IS NOT NULL
    BEGIN
        ;THROW 50102, N'Permit expiration is a scheduled application task.', 1;
    END;

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @today DATE = CAST (SYSDATETIMEOFFSET () AT TIME ZONE 'Eastern Standard Time' AS DATE);
        DECLARE @expiredStatusId INT = (SELECT permitStatusId FROM dbo.permitStatus WHERE statusCode = 'EXPIRED' AND isDeleted = 0);
        DECLARE @changed TABLE (permitId INT PRIMARY KEY);

        UPDATE p
           SET permitStatusId = @expiredStatusId, actualEndDate = COALESCE (p.actualEndDate, p.expirationDate)
        OUTPUT inserted.permitId INTO @changed
          FROM dbo.permit AS p WITH (UPDLOCK)
          JOIN dbo.permitStatus AS s ON s.permitStatusId = p.permitStatusId
         WHERE p.isDeleted = 0 AND p.replacedByPermitId IS NULL AND s.statusCode = 'ISS'
           AND COALESCE (p.actualEndDate, p.expirationDate) < @today
           AND (p.expirationDate <= DATEADD (DAY, -60, @today)
                OR EXISTS (SELECT 1 FROM dbo.permit AS ended
                            JOIN dbo.permitStatus AS es ON es.permitStatusId = ended.permitStatusId
                           WHERE ended.sourcePermitId = p.permitId AND ended.applicationTypeCode = 'RENEWAL'
                             AND (ended.isDeleted = 1 OR es.statusCode IN ('DENIED', 'WITHDRAWN'))))
           AND NOT EXISTS (SELECT 1 FROM dbo.permit AS child
                            JOIN dbo.permitStatus AS cs ON cs.permitStatusId = child.permitStatusId
                           WHERE child.sourcePermitId = p.permitId AND child.isDeleted = 0 AND child.applicationTypeCode = 'RENEWAL'
                             AND cs.statusCode NOT IN ('ISS', 'DENIED', 'WITHDRAWN', 'EXPIRED', 'TERMINATED', 'REPLACED'));

        INSERT dbo.workflowEvent (entityType, entityId, fromStatusCode, toStatusCode, actionCode, comment)
        SELECT 'PERMIT', permitId, 'ISS', 'EXPIRED', 'EXPIRE', N'Permit term expired without a renewal in progress.'
          FROM @changed;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        DECLARE @errorNumber INT = ERROR_NUMBER (), @errorLine INT = ERROR_LINE (), @errorMessage NVARCHAR (MAX) = ERROR_MESSAGE ();
        IF XACT_STATE () <> 0 ROLLBACK TRANSACTION;
        EXEC logs.uspRecordExecutionError
              @ProcedureName = N'[dbo].[uspExpirePermitTerms]'
            , @ExecutionLogId = NULL, @ErrorMessage = @errorMessage, @ErrorNumber = @errorNumber, @ErrorLine = @errorLine;
        ;THROW;
    END CATCH;
END;
GO

EXEC util.uspSetObjectDescription
      @SchemaName = N'dbo'
    , @ObjectType = N'PROCEDURE'
    , @ObjectName = N'uspExpirePermitTerms'
    , @Description = N'Expires lapsed permit terms after the 60-day grace period or the end of an unsuccessful renewal.';
GO

GRANT EXECUTE ON dbo.uspExpirePermitTerms TO applicationRole;
GO
