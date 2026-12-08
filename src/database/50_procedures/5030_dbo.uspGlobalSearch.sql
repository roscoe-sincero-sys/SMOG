SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspGlobalSearch
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Searches permits, licenses, bonds and violations by number or name, for the header search box.

========================================================================================================================
Requirements and Key Dependencies:

dbo.vwPermit, dbo.vwLicense, dbo.vwBond, dbo.vwViolation

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Bonds and violations resolve to their permit (entityId is the permitId), because they are shown on the permit page.

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspGlobalSearch;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspGlobalSearch
      @searchText  NVARCHAR (100)
    , @maxPerType  INT = 5
    , @entityType  VARCHAR (10) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspGlobalSearch]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'SearchLength=', LEN (@searchText), N', MaxPerType=', @maxPerType);

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        DECLARE @search NVARCHAR (102) = N'%' + TRIM (COALESCE (@searchText, N'')) + N'%';

        IF LEN (TRIM (COALESCE (@searchText, N''))) < 2
        BEGIN
            SELECT CAST (NULL AS VARCHAR (10)) AS entityType, CAST (NULL AS INT) AS entityId
                 , CAST (NULL AS NVARCHAR (200)) AS title, CAST (NULL AS NVARCHAR (200)) AS subtitle
                 , CAST (NULL AS NVARCHAR (60)) AS recordNumber
             WHERE 1 = 0;
            RETURN 0;
        END;

        SELECT x.entityType, x.entityId, x.title, x.subtitle, x.recordNumber
          FROM (SELECT * FROM (SELECT TOP (@maxPerType) 'PERMIT' AS entityType, p.permitId AS entityId, p.commonName AS title
                                    , CONCAT (N'Permit ', COALESCE (p.permitNumber, N'(pending)')) AS subtitle, 1 AS grp
                                    , p.permitNumber AS recordNumber
                                 FROM dbo.vwPermit AS p
                                WHERE (@entityType IS NULL OR @entityType = 'PERMIT')
                                  AND (p.commonName LIKE @search OR p.permitNumber LIKE @search OR p.npdesNumber LIKE @search)
                                ORDER BY p.commonName) AS a
                UNION ALL
                SELECT * FROM (SELECT TOP (@maxPerType) 'LICENSE' AS entityType, l.licenseId AS entityId, l.companyName AS title
                                    , CONCAT (N'License ', COALESCE (l.licenseNumber, N'(pending)')) AS subtitle, 2 AS grp
                                    , l.licenseNumber AS recordNumber
                                 FROM dbo.vwLicense AS l
                                WHERE (@entityType IS NULL OR @entityType = 'LICENSE')
                                  AND (l.companyName LIKE @search OR l.licenseNumber LIKE @search)
                                ORDER BY l.companyName) AS b
                UNION ALL
                SELECT * FROM (SELECT TOP (@maxPerType) 'BOND' AS entityType, bo.permitId AS entityId, CONCAT (N'Bond ', bo.bondNumber) AS title
                                    , CONCAT (bo.issuedBy, N' - permit ', COALESCE (p.permitNumber, N'(pending)')) AS subtitle, 3 AS grp
                                    , bo.bondNumber AS recordNumber
                                 FROM dbo.vwBond AS bo JOIN dbo.vwPermit AS p ON p.permitId = bo.permitId
                                WHERE (@entityType IS NULL OR @entityType = 'BOND')
                                  AND (bo.bondNumber LIKE @search OR bo.issuedBy LIKE @search)
                                ORDER BY bo.bondNumber) AS c
                UNION ALL
                SELECT * FROM (SELECT TOP (@maxPerType) 'VIOLATION' AS entityType, v.permitId AS entityId, CONCAT (N'Violation ', v.violationNumber) AS title
                                    , p.commonName AS subtitle, 4 AS grp
                                    , v.violationNumber AS recordNumber
                                 FROM dbo.vwViolation AS v JOIN dbo.vwPermit AS p ON p.permitId = v.permitId
                                WHERE (@entityType IS NULL OR @entityType = 'VIOLATION')
                                  AND (v.violationNumber LIKE @search OR p.commonName LIKE @search)
                                ORDER BY v.violationNumber) AS d
               ) AS x
         ORDER BY x.grp, x.title;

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
    , @ObjectName  = N'uspGlobalSearch'
    , @Description = N'Searches permits, licenses, bonds and violations by number or name, for the header search box.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspGlobalSearch TO applicationRole;
END;
GO
