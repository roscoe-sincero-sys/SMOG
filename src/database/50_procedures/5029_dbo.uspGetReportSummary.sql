SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspGetReportSummary
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Report figures: annual production by year and permit type, and issued permits expiring within the window.

========================================================================================================================
Requirements and Key Dependencies:

dbo.vwAnnualReport, dbo.vwPermit, dbo.vwCounty, dbo.vwPermitStatus

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspGetReportSummary;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspGetReportSummary
      @expiringWithinDays INT = 180
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspGetReportSummary]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'ExpiringWithinDays=', @expiringWithinDays);

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        SELECT a.reportYear
             , p.permitTypeCode
             , COUNT (*)                       AS reportCount
             , SUM (COALESCE (a.tonsMined, 0))      AS tonsMined
             , SUM (COALESCE (a.mineralValue, 0))   AS mineralValue
             , SUM (COALESCE (a.acresDisturbed, 0)) AS acresDisturbed
             , SUM (COALESCE (a.acresReclaimed, 0)) AS acresReclaimed
          FROM dbo.vwAnnualReport AS a
          JOIN dbo.vwPermit       AS p ON p.permitId = a.permitId
         GROUP BY a.reportYear, p.permitTypeCode
         ORDER BY a.reportYear DESC, p.permitTypeCode;

        SELECT p.permitId, p.permitNumber, p.commonName, c.countyName, p.expirationDate
          FROM dbo.vwPermit       AS p
          JOIN dbo.vwCounty       AS c ON c.countyId = p.countyId
          JOIN dbo.vwPermitStatus AS s ON s.permitStatusId = p.permitStatusId
         WHERE s.statusCode = 'ISS'
           AND p.expirationDate BETWEEN CAST (SYSDATETIMEOFFSET () AT TIME ZONE 'Eastern Standard Time' AS DATE)
               AND DATEADD (DAY, @expiringWithinDays, CAST (SYSDATETIMEOFFSET () AT TIME ZONE 'Eastern Standard Time' AS DATE))
         ORDER BY p.expirationDate, p.permitId;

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
    , @ObjectName  = N'uspGetReportSummary'
    , @Description = N'Report figures: annual production by year and permit type, and issued permits expiring within the window.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspGetReportSummary TO applicationRole;
END;
GO
