SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspGetLicense
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Returns one license with its status, the workflow steps for the stepper, and the permits held under it that the caller can see.

========================================================================================================================
Requirements and Key Dependencies:

dbo.vwLicense, dbo.vwLicenseStatus, dbo.vwPermit, dbo.vwPermitStatus

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspGetLicense;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspGetLicense
      @licenseId INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspGetLicense]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'LicenseId=', @licenseId);

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        SELECT l.licenseId
             , l.licenseNumber
             , l.companyName
             , l.controlNumber
             , l.licenseeSsnLast4
             , l.federalTaxId
             , s.statusCode
             , s.statusName
             , s.sortOrder AS statusSortOrder
             , l.isPaused
             , l.applicationDate
             , l.expirationDate
             , l.applicationTypeCode
             , l.sourceLicenseId
             , l.replacedByLicenseId
             , l.actualEndDate
             , pending.pendingApplicationId
             , l.lastActionDate
             , l.modifiedBy
             , l.modifiedDateUtc
          FROM dbo.vwLicense       AS l
          JOIN dbo.vwLicenseStatus AS s ON s.licenseStatusId = l.licenseStatusId
         OUTER APPLY (SELECT TOP (1) a.licenseId AS pendingApplicationId FROM dbo.vwLicense AS a
                       JOIN dbo.vwLicenseStatus AS ast ON ast.licenseStatusId = a.licenseStatusId
                      WHERE a.sourceLicenseId = l.licenseId AND ast.statusCode NOT IN ('ISS', 'DENIED', 'WITHDRAWN', 'EXPIRED')
                      ORDER BY a.licenseId DESC) AS pending
         WHERE l.licenseId = @licenseId;

        SELECT statusCode, statusName, sortOrder, requiresApprover
          FROM dbo.vwLicenseStatus WHERE statusCode NOT IN ('DENIED', 'WITHDRAWN', 'EXPIRED') ORDER BY sortOrder;

        SELECT p.permitId, p.permitNumber, p.commonName
             , CASE WHEN p.isPaused = 1 THEN N'Paused'
                    WHEN s.statusCode = 'ISS' AND p.expirationDate < CAST (GETDATE () AS DATE) THEN N'Expired'
                    ELSE s.statusName END AS statusName
          FROM dbo.vwPermit       AS p
          JOIN dbo.vwPermitStatus AS s ON s.permitStatusId = p.permitStatusId
          JOIN dbo.vwLicense AS holder ON holder.licenseId = p.licenseId
          JOIN dbo.vwLicense AS viewed ON viewed.licenseId = @licenseId
         WHERE ((viewed.replacedByLicenseId IS NOT NULL AND p.licenseId = @licenseId)
             OR (viewed.replacedByLicenseId IS NULL AND p.replacedByPermitId IS NULL
                 AND COALESCE (holder.rootLicenseId, holder.licenseId) = COALESCE (viewed.rootLicenseId, viewed.licenseId)))
           AND (p.applicationTypeCode <> 'TRANSFER' OR s.statusCode IN ('ISS', 'EXPIRED', 'TERMINATED', 'REPLACED'))
         ORDER BY p.commonName;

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
    , @ObjectName  = N'uspGetLicense'
    , @Description = N'Returns one license with its status, the workflow steps for the stepper, and the permits held under it that the caller can see.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspGetLicense TO applicationRole;
END;
GO
