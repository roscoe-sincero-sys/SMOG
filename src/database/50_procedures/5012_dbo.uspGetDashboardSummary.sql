SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspGetDashboardSummary
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Returns the dashboard figures and the permit and license queues (records not yet issued), filtered by row-level security.

========================================================================================================================
Requirements and Key Dependencies:

dbo.vwPermit, dbo.vwLicense, dbo.vwViolation, dbo.vwFeeReceipt, dbo.vwBond, dbo.vwCounty, dbo.vwPermitStatus, dbo.vwLicenseStatus

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Three result sets: summary figures, permit queue, license queue. The Maryland fiscal year starts on July 1.

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspGetDashboardSummary;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspGetDashboardSummary
      @queueSize INT = 8
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspGetDashboardSummary]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'QueueSize=', @queueSize);

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        SELECT (SELECT COUNT (*) FROM dbo.vwPermit)                                                AS permitCount
             , (SELECT COUNT (*) FROM dbo.vwLicense)                                               AS licenseCount
             , (SELECT COUNT (*) FROM dbo.vwViolation WHERE violationStatusCode = 'INVESTIGATED')  AS openViolationCount
             , (SELECT COUNT (*) FROM dbo.vwFeeReceipt WHERE receiptStatusCode = 'PROCESSED')      AS receiptCount
             , (SELECT COALESCE (SUM (amount), 0) FROM dbo.vwFeeReceipt WHERE receiptStatusCode = 'PROCESSED'
                   AND receivedDate >= DATEFROMPARTS (YEAR (GETDATE ()) - CASE WHEN MONTH (GETDATE ()) < 7 THEN 1 ELSE 0 END, 7, 1))
                                                                                                   AS receiptTotalFiscalYear
             , (SELECT COUNT (*) FROM dbo.vwBond WHERE bondStatusCode = 'PENDING')                 AS pendingBondCount;

        SELECT TOP (@queueSize)
               p.permitId, p.permitNumber, p.commonName, c.countyName, s.statusCode, s.statusName
          FROM dbo.vwPermit       AS p
          JOIN dbo.vwCounty       AS c ON c.countyId = p.countyId
          JOIN dbo.vwPermitStatus AS s ON s.permitStatusId = p.permitStatusId
         WHERE s.statusCode NOT IN ('ISS', 'DENIED', 'WITHDRAWN', 'EXPIRED', 'TERMINATED', 'REPLACED') AND p.isPaused = 0
         ORDER BY s.sortOrder DESC, p.modifiedDateUtc DESC, p.permitId;

        SELECT TOP (@queueSize)
               l.licenseId, l.licenseNumber, l.companyName, s.statusCode, s.statusName
          FROM dbo.vwLicense       AS l
          JOIN dbo.vwLicenseStatus AS s ON s.licenseStatusId = l.licenseStatusId
         WHERE s.statusCode NOT IN ('ISS', 'DENIED', 'WITHDRAWN', 'EXPIRED') AND l.isPaused = 0
         ORDER BY s.sortOrder DESC, l.modifiedDateUtc DESC, l.licenseId;

        -- =========================================================================================
        -- ===== End of the procedure's own work. ===================================================
        -- =========================================================================================

    END TRY
    BEGIN CATCH

        SELECT @ErrorNumber = ERROR_NUMBER ()
             , @ErrorProc   = ERROR_PROCEDURE ()
             , @ErrorLine   = ERROR_LINE ()
             , @ErrorMsg    = ERROR_MESSAGE ()
                            + N' (error '  + CAST (ERROR_NUMBER () AS NVARCHAR (11))
                            + N', line '   + CAST (ERROR_LINE ()   AS NVARCHAR (11)) + N')';

        EXEC logs.uspRecordExecutionError
              @ProcedureName   = @ProcName
            , @KeyParameters   = @KeyParameters
            , @ExecutionLogId  = NULL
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
    , @ObjectName  = N'uspGetDashboardSummary'
    , @Description = N'Returns the dashboard figures and the permit and license queues (records not yet issued), filtered by row-level security.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspGetDashboardSummary TO applicationRole;
END;
GO
