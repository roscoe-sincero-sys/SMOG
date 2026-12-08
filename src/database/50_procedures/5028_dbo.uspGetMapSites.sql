SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspGetMapSites
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Permits with coordinates, for the GIS site map and its accessible table alternative.

========================================================================================================================
Requirements and Key Dependencies:

dbo.vwPermit, dbo.vwCounty, dbo.vwPermitStatus

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspGetMapSites;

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
Description:	Returns at most @maxRows sites.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspGetMapSites
      @maxRows INT = 1000
    , @searchText       NVARCHAR (100) = NULL
    , @countyId         INT            = NULL
    , @permitTypeCode   CHAR (2)       = NULL
    , @permitStatusCode VARCHAR (10)   = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspGetMapSites]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'MaxRows=', @maxRows);

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        IF @maxRows NOT BETWEEN 1 AND 5000
        BEGIN
            ;THROW 50000, N'@maxRows must be between 1 and 5000.', 1;
        END;

        DECLARE @search NVARCHAR (102) = CASE WHEN NULLIF (TRIM (@searchText), N'') IS NULL THEN NULL
                                              ELSE N'%' + TRIM (@searchText) + N'%' END;

        SELECT TOP (@maxRows)
               p.permitId
             , p.permitNumber
             , p.commonName
             , p.permitTypeCode
             , c.countyName
             , s.statusName
             , p.latitude
             , p.longitude
             , p.acreage
             , COUNT (*) OVER () AS totalMatches
          FROM dbo.vwPermit       AS p
          JOIN dbo.vwCounty       AS c ON c.countyId = p.countyId
          JOIN dbo.vwPermitStatus AS s ON s.permitStatusId = p.permitStatusId
         WHERE p.latitude IS NOT NULL AND p.longitude IS NOT NULL
           AND (@search IS NULL OR p.commonName LIKE @search OR p.permitNumber LIKE @search OR p.npdesNumber LIKE @search)
           AND (@countyId IS NULL OR p.countyId = @countyId)
           AND (@permitTypeCode IS NULL OR p.permitTypeCode = @permitTypeCode)
           AND (@permitStatusCode IS NULL OR s.statusCode = @permitStatusCode)
         ORDER BY p.commonName, p.permitId;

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
    , @ObjectName  = N'uspGetMapSites'
    , @Description = N'Permits with coordinates matching text, county, permit type and status, for the GIS map and table.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspGetMapSites TO applicationRole;
END;
GO
