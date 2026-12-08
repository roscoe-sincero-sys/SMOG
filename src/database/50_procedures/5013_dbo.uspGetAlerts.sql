SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspGetAlerts
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Returns items needing attention: bonds awaiting a decision or a replacement, permits expiring soon, licenses awaiting an MDE decision, and violations past due.

========================================================================================================================
Requirements and Key Dependencies:

dbo.vwBond, dbo.vwPermit, dbo.vwPermitStatus, dbo.vwLicense, dbo.vwLicenseStatus, dbo.vwViolation

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspGetAlerts;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-SEC-REVIEW
Description:	Returns at most @maxRows alerts, most severe first.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspGetAlerts
      @expiringWithinDays INT = 90
    , @maxRows            INT = 50
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspGetAlerts]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'ExpiringWithinDays=', @expiringWithinDays, N', MaxRows=', @maxRows);

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        DECLARE @today DATE = CAST (GETDATE () AS DATE);

        SELECT TOP (@maxRows) x.alertType, x.severity, x.title, x.detail, x.entityType, x.entityId, x.dueDate
          FROM (
                SELECT 'BOND_REPLACEMENT' AS alertType, 'warning' AS severity
                     , N'Bond replacement due' AS title
                     , CONCAT (N'Permit ', COALESCE (p.permitNumber, N'(pending)'), N' bond ', b.bondNumber, N' replacement due ', CONVERT (CHAR (10), b.replacementDueDate, 23)) AS detail
                     , 'PERMIT' AS entityType, p.permitId AS entityId, b.replacementDueDate AS dueDate
                  FROM dbo.vwBond AS b JOIN dbo.vwPermit AS p ON p.permitId = b.permitId
                 WHERE b.replacementDueDate IS NOT NULL AND b.replacementDueDate <= DATEADD (DAY, 30, @today)
                   AND b.bondStatusCode <> 'RELEASED'
                UNION ALL
                SELECT 'BOND_DECISION', 'info', N'Bond awaiting decision'
                     , CONCAT (N'Bond ', b.bondNumber, N' on permit ', COALESCE (p.permitNumber, N'(pending)'), N' is under review')
                     , 'PERMIT', p.permitId, NULL
                  FROM dbo.vwBond AS b JOIN dbo.vwPermit AS p ON p.permitId = b.permitId
                 WHERE b.decisionCode = 'UNDER REVIEW'
                UNION ALL
                SELECT 'PERMIT_EXPIRING', 'warning', N'Permit expiring'
                     , CONCAT (p.commonName, N' (', COALESCE (p.permitNumber, N'pending'), N') expires ', CONVERT (CHAR (10), COALESCE (p.actualEndDate, p.expirationDate), 23))
                     , 'PERMIT', p.permitId, COALESCE (p.actualEndDate, p.expirationDate)
                  FROM dbo.vwPermit AS p JOIN dbo.vwPermitStatus AS s ON s.permitStatusId = p.permitStatusId
                 WHERE s.statusCode = 'ISS' AND COALESCE (p.actualEndDate, p.expirationDate) <= DATEADD (DAY, @expiringWithinDays, @today)
                UNION ALL
                SELECT 'LICENSE_DECISION', 'info', N'License awaiting MDE decision'
                     , CONCAT (l.companyName, N' application is at ', s.statusName)
                     , 'LICENSE', l.licenseId, NULL
                  FROM dbo.vwLicense AS l JOIN dbo.vwLicenseStatus AS s ON s.licenseStatusId = l.licenseStatusId
                 WHERE s.statusCode IN ('REV', 'DEC') AND l.isPaused = 0
                UNION ALL
                SELECT 'VIOLATION_PAST_DUE', 'error', N'Violation past due'
                     , CONCAT (v.violationNumber, N' for ', p.commonName, N' was due ', CONVERT (CHAR (10), v.dueDate, 23))
                     , 'PERMIT', p.permitId, v.dueDate
                  FROM dbo.vwViolation AS v JOIN dbo.vwPermit AS p ON p.permitId = v.permitId
                 WHERE v.violationStatusCode = 'INVESTIGATED' AND v.dueDate < @today
               ) AS x
         ORDER BY CASE x.severity WHEN 'error' THEN 1 WHEN 'warning' THEN 2 ELSE 3 END, x.dueDate, x.title;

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
    , @ObjectName  = N'uspGetAlerts'
    , @Description = N'Returns items needing attention: bonds awaiting a decision or a replacement, permits expiring soon, licenses awaiting an MDE decision, and violations past due.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspGetAlerts TO applicationRole;
END;
GO
