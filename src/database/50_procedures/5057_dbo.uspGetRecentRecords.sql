SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/*
ObjectName:   dbo.uspGetRecentRecords
Author:       SMOG development team
CreateDate:   2026-12-06
Description:  The current user's three most recently changed visible records, or three recent visible records when there is no personal work.
Modification History:
    2026-12-06  Initial version.
*/
CREATE OR ALTER PROCEDURE dbo.uspGetRecentRecords
    @entityType VARCHAR (10)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        DECLARE @module VARCHAR (10) = CASE @entityType WHEN 'PERMIT' THEN 'permits' WHEN 'LICENSE' THEN 'licenses' END;
        IF @module IS NULL
        BEGIN
            ;THROW 50000, N'Unknown record type.', 1;
        END;
        IF auth.udfActorCan ('read') = 0 OR auth.udfActorCan (@module) = 0
        BEGIN
            ;THROW 50102, N'Your role does not permit opening this module.', 1;
        END;

        DECLARE @actorAppUserId INT = TRY_CONVERT (INT, SESSION_CONTEXT (N'AppUserId'));

        -- Join to the same active, row-level-secured records that the grids use, including for the fallback.
        WITH VisibleRecords AS
        (
            SELECT p.permitId AS recordId, p.permitNumber AS recordNumber, p.commonName AS recordName, c.countyName
                 , CAST (NULL AS INT) AS controlNumber
                 , CASE WHEN p.isPaused = 1 THEN 'PAUSED' ELSE s.statusCode END AS statusCode
                 , CASE WHEN p.isPaused = 1 THEN N'Paused' ELSE s.statusName END AS statusName, p.modifiedDateUtc
              FROM dbo.vwPermit AS p
              JOIN dbo.vwCounty AS c ON c.countyId = p.countyId
              JOIN dbo.vwPermitStatus AS s ON s.permitStatusId = p.permitStatusId
             WHERE @entityType = 'PERMIT'
            UNION ALL
            SELECT l.licenseId, l.licenseNumber, l.companyName, NULL, l.controlNumber
                 , CASE WHEN l.isPaused = 1 THEN 'PAUSED' WHEN validity.isExpired = 1 THEN 'EXP' ELSE s.statusCode END
                 , CASE WHEN l.isPaused = 1 THEN N'Paused' WHEN validity.isExpired = 1 THEN N'Expired' ELSE s.statusName END, l.modifiedDateUtc
              FROM dbo.vwLicense AS l
              JOIN dbo.vwLicenseStatus AS s ON s.licenseStatusId = l.licenseStatusId
             CROSS APPLY (VALUES (CASE WHEN s.statusCode = 'ISS' AND l.expirationDate < CAST (GETDATE () AS DATE) THEN 1 ELSE 0 END)) AS validity (isExpired)
             WHERE @entityType = 'LICENSE'
        ), Latest AS
        (
            SELECT TOP (3) r.recordId, r.recordNumber, r.recordName, r.countyName, r.controlNumber, r.statusCode, r.statusName
                 , COALESCE (h.changedUtc, r.modifiedDateUtc) AS changedUtc
                 , CAST (CASE WHEN h.entityId IS NULL THEN 0 ELSE 1 END AS BIT) AS isPersonal
              FROM VisibleRecords AS r
              LEFT JOIN auth.recentRecordChange AS h ON h.entityId = r.recordId AND h.actorAppUserId = @actorAppUserId
                  AND h.entityType = @entityType AND h.isDeleted = 0
             ORDER BY isPersonal DESC, changedUtc DESC, r.recordId DESC
        ), WithPersonalFlag AS
        (
            SELECT l.*, MAX (CAST (l.isPersonal AS TINYINT)) OVER () AS hasPersonal
              FROM Latest AS l
        )
        SELECT recordId, recordNumber, recordName, countyName, controlNumber, statusCode, statusName, changedUtc, isPersonal
          FROM WithPersonalFlag
         WHERE isPersonal = 1 OR hasPersonal = 0
         ORDER BY changedUtc DESC, recordId DESC;
    END TRY
    BEGIN CATCH
        DECLARE @errorMessage NVARCHAR (MAX) = ERROR_MESSAGE (),
                @errorNumber INT = ERROR_NUMBER (), @errorLine INT = ERROR_LINE ();
        EXEC logs.uspRecordExecutionError
              @ProcedureName = N'[dbo].[uspGetRecentRecords]'
            , @ExecutionLogId = NULL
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
    , @ObjectName = N'uspGetRecentRecords'
    , @Description = N'Up to three visible permits or licenses recently changed by the current user, with a general fallback.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspGetRecentRecords TO applicationRole;
END;
GO
