SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspGetPermit
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Returns one permit with its license, county, status, reviewer and bond position, plus the workflow steps for the stepper.

========================================================================================================================
Requirements and Key Dependencies:

dbo.vwPermit, dbo.vwCounty, dbo.vwPermitStatus, dbo.vwLicense, dbo.vwBond, auth.appUser

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

An empty first result set means the permit does not exist or row-level security hides it; the application answers 404
in both cases so the existence of a hidden permit is not disclosed.

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspGetPermit;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspGetPermit
      @permitId INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspGetPermit]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'PermitId=', @permitId);

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        SELECT p.permitId
             , p.permitNumber
             , p.commonName
             , p.permitTypeCode
             , p.licenseId
             , l.licenseNumber
             , l.companyName
             , p.countyId
             , c.countyName
             , s.statusCode
             , s.statusName
             , s.sortOrder AS statusSortOrder
             , p.isPaused
             , p.reviewerAppUserId
             , ru.displayName AS reviewerName
             , p.acreage
             , p.npdesNumber
             , p.sicCode
             , p.applicationReceivedDate
             , p.applicationTypeCode
             , p.sourcePermitId
             , p.replacedByPermitId
             , p.actualEndDate
             , p.transferConsentConfirmed
             , pending.pendingApplicationId
             , COALESCE (pending.hasPendingRenewal, CAST (0 AS BIT)) AS hasPendingRenewal
             , p.effectiveDate
             , p.expirationDate
             , p.latitude
             , p.longitude
             , p.ownerFirstName
             , p.ownerLastName
             , p.ownerSsnLast4
             , p.federalTaxId
             , p.wetlandAcres
             , p.blastingRequired
             , p.reforestationRequired
             , p.bondRatePerAcre
             , CAST (COALESCE (p.acreage, 0) * p.bondRatePerAcre AS DECIMAL (14, 2)) AS requiredBondAmount
             , (SELECT COALESCE (SUM (b.bondAmount), 0) FROM dbo.vwBond AS b
                 WHERE b.permitId = p.permitId AND b.bondStatusCode = 'ISSUED') AS bondCoverageAmount
             , p.modifiedBy
             , p.modifiedDateUtc
          FROM dbo.vwPermit       AS p
          JOIN dbo.vwCounty       AS c ON c.countyId = p.countyId
          JOIN dbo.vwPermitStatus AS s ON s.permitStatusId = p.permitStatusId
          LEFT JOIN dbo.vwLicense AS l ON l.licenseId = p.licenseId
          LEFT JOIN auth.appUser  AS ru ON ru.appUserId = p.reviewerAppUserId
         OUTER APPLY (SELECT TOP (1) a.permitId AS pendingApplicationId,
                            CAST (CASE WHEN a.applicationTypeCode = 'RENEWAL' THEN 1 ELSE 0 END AS BIT) AS hasPendingRenewal
                        FROM dbo.vwPermit AS a JOIN dbo.vwPermitStatus AS ast ON ast.permitStatusId = a.permitStatusId
                       WHERE a.sourcePermitId = p.permitId
                         AND ast.statusCode NOT IN ('ISS', 'DENIED', 'WITHDRAWN', 'EXPIRED', 'TERMINATED', 'REPLACED')
                       ORDER BY a.permitId DESC) AS pending
         WHERE p.permitId = @permitId;

        SELECT statusCode, statusName, sortOrder, requiresApprover
          FROM dbo.vwPermitStatus WHERE statusCode NOT IN ('DENIED', 'WITHDRAWN', 'EXPIRED', 'TERMINATED', 'REPLACED') ORDER BY sortOrder;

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
    , @ObjectName  = N'uspGetPermit'
    , @Description = N'Returns one permit with its license, county, status, reviewer and bond position, plus the workflow steps for the stepper.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspGetPermit TO applicationRole;
END;
GO
