SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/*
ObjectName:   dbo.uspGetFollowUpChoices
Author:       SMOG development team
CreateDate:   2026-12-06
Description:  Lists licensees and their eligible surface mining permits for a follow-up application.
Modification History:
    2026-12-06  Initial version.
*/
CREATE OR ALTER PROCEDURE dbo.uspGetFollowUpChoices
      @licenseeId INT = NULL
AS
BEGIN
    SET NOCOUNT ON;

    BEGIN TRY
        IF auth.udfActorCan ('permits.insert') = 0
        BEGIN
            ;THROW 50102, N'Your role does not permit starting a permit application.', 1;
        END;

        DECLARE @today DATE = CAST (SYSDATETIMEOFFSET () AT TIME ZONE 'Eastern Standard Time' AS DATE);
        DECLARE @licenseRootId INT = (SELECT COALESCE (rootLicenseId, licenseId) FROM dbo.vwLicense WHERE licenseId = @licenseeId);

        SELECT l.licenseId, l.companyName, l.licenseNumber,
               CAST (CASE WHEN s.statusCode = 'ISS' AND (l.expirationDate IS NULL OR l.expirationDate >= @today) THEN 1 ELSE 0 END AS BIT) AS isActive
          FROM dbo.vwLicense AS l JOIN dbo.vwLicenseStatus AS s ON s.licenseStatusId = l.licenseStatusId
         WHERE (l.replacedByLicenseId IS NULL AND s.statusCode IN ('ISS', 'EXPIRED')) OR l.licenseId = @licenseeId
         ORDER BY l.companyName, l.licenseId;

        SELECT p.permitId, p.permitNumber, p.commonName, p.expirationDate,
               CAST (CASE WHEN s.statusCode = 'ISS' AND (COALESCE (p.actualEndDate, p.expirationDate) >= @today
                         OR COALESCE (p.actualEndDate, p.expirationDate) IS NULL) THEN 1 ELSE 0 END AS BIT) AS canTransferOrModify,
               pending.permitId AS pendingApplicationId
          FROM dbo.vwPermit AS p
          JOIN dbo.vwPermitStatus AS s ON s.permitStatusId = p.permitStatusId
          JOIN dbo.vwLicense AS l ON l.licenseId = p.licenseId AND COALESCE (l.rootLicenseId, l.licenseId) = @licenseRootId
         OUTER APPLY (SELECT TOP (1) a.permitId FROM dbo.vwPermit AS a
                       JOIN dbo.vwPermitStatus AS ast ON ast.permitStatusId = a.permitStatusId
                      WHERE a.sourcePermitId = p.permitId
                        AND ast.statusCode NOT IN ('ISS', 'DENIED', 'WITHDRAWN', 'EXPIRED', 'TERMINATED', 'REPLACED')
                      ORDER BY a.permitId DESC) AS pending
         WHERE p.permitTypeCode = 'SP' AND p.permitNumber IS NOT NULL AND p.replacedByPermitId IS NULL
           AND s.statusCode IN ('ISS', 'EXPIRED')
         ORDER BY p.commonName, p.permitId;
    END TRY
    BEGIN CATCH
        DECLARE @errorNumber INT = ERROR_NUMBER (), @errorLine INT = ERROR_LINE (), @errorMessage NVARCHAR (MAX) = ERROR_MESSAGE ();
        EXEC logs.uspRecordExecutionError
              @ProcedureName = N'[dbo].[uspGetFollowUpChoices]'
            , @ExecutionLogId = NULL, @ErrorMessage = @errorMessage, @ErrorNumber = @errorNumber, @ErrorLine = @errorLine;
        ;THROW;
    END CATCH;
END;
GO

EXEC util.uspSetObjectDescription
      @SchemaName = N'dbo'
    , @ObjectType = N'PROCEDURE'
    , @ObjectName = N'uspGetFollowUpChoices'
    , @Description = N'Returns licensees and surface mining permit choices for the selected licensee.';
GO

GRANT EXECUTE ON dbo.uspGetFollowUpChoices TO applicationRole;
GO
