SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspGetViolations
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

One page of notices of violation matching the filters, or the most recently entered notices.

========================================================================================================================
Requirements and Key Dependencies:

dbo.vwViolation, dbo.vwPermit

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspGetViolations;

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
Description:	Returns at most @maxRows rows (open notices first) and the total number of matches.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspGetViolations
      @searchText           NVARCHAR (100) = NULL
    , @violationStatusCode  VARCHAR (20)   = NULL
    , @maxRows              INT            = 200
    , @countyId             INT            = NULL
    , @issuedFrom           DATE           = NULL
    , @issuedThrough        DATE           = NULL
    , @violationId          INT            = NULL
    , @deadlineDays         INT            = NULL
    , @pageNumber           INT            = 1
    , @latestEntered        BIT            = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspGetViolations]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'Status=', @violationStatusCode, N', SearchLength=', LEN (@searchText),
                                N', MaxRows=', @maxRows, N', PageNumber=', @pageNumber, N', LatestEntered=', @latestEntered);

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        DECLARE @search NVARCHAR (102) = CASE WHEN NULLIF (TRIM (@searchText), N'') IS NULL THEN NULL
                                              ELSE N'%' + TRIM (@searchText) + N'%' END;
        DECLARE @today DATE = CAST (SYSDATETIMEOFFSET () AT TIME ZONE 'Eastern Standard Time' AS DATE);

        IF @maxRows NOT BETWEEN 1 AND 1000
        BEGIN
            ;THROW 50000, N'@maxRows must be between 1 and 1000.', 1;
        END;

        IF @pageNumber < 1
        BEGIN
            ;THROW 50000, N'@pageNumber must be greater than zero.', 1;
        END;

        -- The recent cards use entry time and do not need a match count.
        IF @latestEntered = 1
        BEGIN
            SELECT TOP (@maxRows)
                   v.violationId
                 , v.violationNumber
                 , v.permitId
                 , p.permitNumber
                 , p.commonName
                 , v.reason
                 , v.penaltyAmount
                 , v.violationStatusCode
                 , v.issuedDate
                 , v.dueDate
                 , v.resolvedDate
                 , v.createdDateUtc
                 , c.countyName
              FROM dbo.vwViolation AS v
              JOIN dbo.vwPermit    AS p ON p.permitId = v.permitId
              JOIN dbo.vwCounty    AS c ON c.countyId = p.countyId
             ORDER BY v.createdDateUtc DESC, v.violationId DESC;
            RETURN 0;
        END;

        SELECT v.violationId
             , v.violationNumber
             , v.permitId
             , p.permitNumber
             , p.commonName
             , v.reason
             , v.penaltyAmount
             , v.violationStatusCode
             , v.issuedDate
             , v.dueDate
             , v.resolvedDate
             , COUNT (*) OVER () AS totalMatches
             , c.countyName
          FROM dbo.vwViolation AS v
          JOIN dbo.vwPermit    AS p ON p.permitId = v.permitId
          JOIN dbo.vwCounty    AS c ON c.countyId = p.countyId
         WHERE (@search IS NULL OR v.violationNumber LIKE @search OR p.commonName LIKE @search
                OR p.permitNumber LIKE @search OR v.reason LIKE @search)
           AND (@violationStatusCode IS NULL OR v.violationStatusCode = @violationStatusCode)
           AND (@countyId IS NULL OR p.countyId = @countyId)
           AND (@issuedFrom IS NULL OR v.issuedDate >= @issuedFrom)
           AND (@issuedThrough IS NULL OR v.issuedDate <= @issuedThrough)
           AND (@violationId IS NULL OR v.violationId = @violationId)
           AND (@deadlineDays IS NULL OR (v.violationStatusCode = 'INVESTIGATED' AND
                ((@deadlineDays = -1 AND v.dueDate < @today)
                 OR (@deadlineDays = 30 AND v.dueDate BETWEEN @today AND DATEADD (DAY, 30, @today)))))
         ORDER BY CASE v.violationStatusCode WHEN 'INVESTIGATED' THEN 0 ELSE 1 END, v.issuedDate DESC, v.violationId DESC
        OFFSET (CONVERT (BIGINT, @pageNumber) - 1) * @maxRows ROWS
         FETCH NEXT @maxRows ROWS ONLY;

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
    , @ObjectName  = N'uspGetViolations'
    , @Description = N'A page of notices filtered by text, status, county, issue dates or an open notice deadline, or the most recently entered notices.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspGetViolations TO applicationRole;
END;
GO
