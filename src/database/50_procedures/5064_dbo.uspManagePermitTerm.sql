SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/*
ObjectName:   dbo.uspManagePermitTerm
Author:       SMOG development team
CreateDate:   2026-12-06
Description:  Closes, terminates or extends an issued permit term.
Modification History:
    2026-12-06  Initial version.
*/
CREATE OR ALTER PROCEDURE dbo.uspManagePermitTerm
      @permitId INT
    , @action VARCHAR (10)
    , @extensionEndDate DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        IF auth.udfActorCan ('permits.update') = 0
        BEGIN
            ;THROW 50102, N'Your role does not permit changing an issued permit term.', 1;
        END;
        IF @action IS NULL OR @action NOT IN ('EXPIRE', 'TERMINATE', 'EXTEND')
        BEGIN
            ;THROW 50103, N'Choose a permit term action.', 1;
        END;

        BEGIN TRANSACTION;

        DECLARE @today DATE = CAST (SYSDATETIMEOFFSET () AT TIME ZONE 'Eastern Standard Time' AS DATE);
        DECLARE @current VARCHAR (10), @expirationDate DATE, @actualEndDate DATE, @effectiveDate DATE, @replacement INT;
        SELECT @current = s.statusCode, @expirationDate = p.expirationDate, @actualEndDate = p.actualEndDate,
               @effectiveDate = p.effectiveDate, @replacement = p.replacedByPermitId
          FROM dbo.permit AS p WITH (UPDLOCK, HOLDLOCK)
          JOIN dbo.permitStatus AS s ON s.permitStatusId = p.permitStatusId
         WHERE p.permitId = @permitId AND p.isDeleted = 0;
        IF @current IS NULL
        BEGIN
            ;THROW 50100, N'Permit not found.', 1;
        END;
        IF @current <> 'ISS' OR @replacement IS NOT NULL
        BEGIN
            ;THROW 50103, N'Choose a current issued permit term.', 1;
        END;

        DECLARE @endDate DATE = COALESCE (@actualEndDate, @expirationDate);
        DECLARE @pendingRenewal BIT = CASE WHEN EXISTS (
            SELECT 1 FROM dbo.permit AS child JOIN dbo.permitStatus AS s ON s.permitStatusId = child.permitStatusId
             WHERE child.sourcePermitId = @permitId AND child.isDeleted = 0 AND child.applicationTypeCode = 'RENEWAL'
               AND s.statusCode NOT IN ('ISS', 'DENIED', 'WITHDRAWN', 'EXPIRED', 'TERMINATED', 'REPLACED')) THEN 1 ELSE 0 END;

        IF @action = 'EXPIRE' AND (@endDate IS NULL OR @endDate >= @today OR @pendingRenewal = 1)
        BEGIN
            ;THROW 50103, N'A permit can be marked expired after its end date when no renewal is in progress.', 1;
        END;
        IF @action = 'TERMINATE' AND (@endDate < @today OR @effectiveDate > @today)
        BEGIN
            ;THROW 50103, N'Only a permit term in effect can be terminated.', 1;
        END;
        IF @action = 'EXTEND'
           AND (@pendingRenewal = 0 OR @endDate IS NULL OR @extensionEndDate IS NULL
                OR @extensionEndDate <= @endDate OR @extensionEndDate <= @today)
        BEGIN
            ;THROW 50103, N'An extension requires a pending renewal and a future date after the current end date.', 1;
        END;

        DECLARE @newStatus VARCHAR (10) = CASE @action WHEN 'EXPIRE' THEN 'EXPIRED' WHEN 'TERMINATE' THEN 'TERMINATED' ELSE 'ISS' END;
        DECLARE @newStatusId INT = (SELECT permitStatusId FROM dbo.permitStatus WHERE statusCode = @newStatus AND isDeleted = 0);
        SET @endDate = CASE @action WHEN 'TERMINATE' THEN @today WHEN 'EXTEND' THEN @extensionEndDate ELSE @endDate END;

        UPDATE dbo.permit SET permitStatusId = @newStatusId, actualEndDate = @endDate WHERE permitId = @permitId;
        INSERT dbo.workflowEvent (entityType, entityId, fromStatusCode, toStatusCode, actionCode, actorAppUserId, comment)
        VALUES ('PERMIT', @permitId, 'ISS', @newStatus, @action, TRY_CONVERT (INT, SESSION_CONTEXT (N'AppUserId')),
                CASE @action WHEN 'EXTEND' THEN CONCAT (N'Extended through ', CONVERT (CHAR (10), @endDate, 23), N'.') END);
        EXEC auth.uspRecordRecentChange @entityType = 'PERMIT', @entityId = @permitId;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        DECLARE @errorNumber INT = ERROR_NUMBER (), @errorLine INT = ERROR_LINE (), @errorMessage NVARCHAR (MAX) = ERROR_MESSAGE ();
        IF XACT_STATE () <> 0 ROLLBACK TRANSACTION;
        EXEC logs.uspRecordExecutionError
              @ProcedureName = N'[dbo].[uspManagePermitTerm]'
            , @ExecutionLogId = NULL, @ErrorMessage = @errorMessage, @ErrorNumber = @errorNumber, @ErrorLine = @errorLine;
        ;THROW;
    END CATCH;
END;
GO

EXEC util.uspSetObjectDescription
      @SchemaName = N'dbo'
    , @ObjectType = N'PROCEDURE'
    , @ObjectName = N'uspManagePermitTerm'
    , @Description = N'Applies an authorized closure, termination or extension to a current issued permit.';
GO

GRANT EXECUTE ON dbo.uspManagePermitTerm TO applicationRole;
GO
