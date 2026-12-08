SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/*
ObjectName:   dbo.uspGetTermHistory
Author:       SMOG development team
CreateDate:   2026-12-06
Description:  Lists applications and issued terms sharing a permit or license identity.
Modification History:
    2026-12-06  Initial version.
*/
CREATE OR ALTER PROCEDURE dbo.uspGetTermHistory
      @entityType VARCHAR (10)
    , @entityId   INT
AS
BEGIN
    SET NOCOUNT ON;

    BEGIN TRY
        DECLARE @module VARCHAR (10) = CASE @entityType WHEN 'PERMIT' THEN 'permits' WHEN 'LICENSE' THEN 'licenses' END;
        IF @module IS NULL OR auth.udfActorCan ('read') = 0 OR auth.udfActorCan (@module) = 0
        BEGIN
            ;THROW 50102, N'Your role does not permit opening this history.', 1;
        END;

        DECLARE @rootId INT;
        IF @entityType = 'PERMIT'
        BEGIN
            SELECT @rootId = COALESCE (rootPermitId, permitId) FROM dbo.vwPermit WHERE permitId = @entityId;
            IF @rootId IS NULL
            BEGIN
                ;THROW 50100, N'Permit not found.', 1;
            END;

            SELECT p.permitId AS recordId, p.permitNumber AS recordNumber, p.commonName AS recordName,
                   p.applicationTypeCode, CASE WHEN p.isPaused = 1 THEN N'Paused' ELSE s.statusName END AS statusName,
                   l.companyName AS licenseeName, p.latitude, p.longitude, p.applicationReceivedDate AS receivedDate,
                   CASE WHEN s.statusCode IN ('ISS', 'EXPIRED', 'TERMINATED', 'REPLACED') THEN p.effectiveDate END AS startDate,
                   p.expirationDate, p.actualEndDate
              FROM dbo.vwPermit AS p
              JOIN dbo.vwPermitStatus AS s ON s.permitStatusId = p.permitStatusId
              LEFT JOIN dbo.vwLicense AS l ON l.licenseId = p.licenseId
             WHERE p.permitId = @rootId OR p.rootPermitId = @rootId
             ORDER BY p.createdDateUtc DESC, p.permitId DESC;
        END
        ELSE
        BEGIN
            SELECT @rootId = COALESCE (rootLicenseId, licenseId) FROM dbo.vwLicense WHERE licenseId = @entityId;
            IF @rootId IS NULL
            BEGIN
                ;THROW 50100, N'License not found.', 1;
            END;

            SELECT l.licenseId AS recordId, l.licenseNumber AS recordNumber, l.companyName AS recordName,
                   l.applicationTypeCode, CASE WHEN l.isPaused = 1 THEN N'Paused'
                        WHEN s.statusCode = 'ISS' AND l.expirationDate < CAST (SYSDATETIMEOFFSET () AT TIME ZONE 'Eastern Standard Time' AS DATE) THEN N'Expired'
                        ELSE s.statusName END AS statusName,
                   l.companyName AS licenseeName, l.applicationDate AS receivedDate,
                   CAST (issue.occurredUtc AT TIME ZONE 'UTC' AT TIME ZONE 'Eastern Standard Time' AS DATE) AS startDate,
                   l.expirationDate, l.actualEndDate
              FROM dbo.vwLicense AS l
              JOIN dbo.vwLicenseStatus AS s ON s.licenseStatusId = l.licenseStatusId
             OUTER APPLY (SELECT TOP (1) e.occurredUtc FROM dbo.workflowEvent AS e
                           WHERE e.entityType = 'LICENSE' AND e.entityId = l.licenseId AND e.actionCode = 'STEP'
                             AND e.toStatusCode = 'ISS' AND e.fromStatusCode IS NOT NULL AND e.isDeleted = 0
                           ORDER BY e.occurredUtc, e.workflowEventId) AS issue
             WHERE l.licenseId = @rootId OR l.rootLicenseId = @rootId
             ORDER BY l.createdDateUtc DESC, l.licenseId DESC;
        END;
    END TRY
    BEGIN CATCH
        DECLARE @errorNumber INT = ERROR_NUMBER (), @errorLine INT = ERROR_LINE (), @errorMessage NVARCHAR (MAX) = ERROR_MESSAGE ();
        EXEC logs.uspRecordExecutionError
              @ProcedureName = N'[dbo].[uspGetTermHistory]'
            , @ExecutionLogId = NULL, @ErrorMessage = @errorMessage, @ErrorNumber = @errorNumber, @ErrorLine = @errorLine;
        ;THROW;
    END CATCH;
END;
GO

EXEC util.uspSetObjectDescription
      @SchemaName = N'dbo'
    , @ObjectType = N'PROCEDURE'
    , @ObjectName = N'uspGetTermHistory'
    , @Description = N'Returns visible applications and terms grouped by the original permit or license.';
GO

GRANT EXECUTE ON dbo.uspGetTermHistory TO applicationRole;
GO
