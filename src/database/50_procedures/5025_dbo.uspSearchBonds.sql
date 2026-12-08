SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspSearchBonds
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

One page of bonds matching the search text and status, with the total match count, for the bond register.

========================================================================================================================
Requirements and Key Dependencies:

dbo.vwBond, dbo.vwPermit

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspSearchBonds;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspSearchBonds
      @searchText      NVARCHAR (100) = NULL
    , @bondStatusCode  VARCHAR (20)   = NULL
    , @pageNumber      INT           = 1
    , @pageSize        INT           = 25
    , @sortBy          NVARCHAR (30) = N'issueDate'
    , @sortDescending  BIT           = 0
    , @bondTypeCode     CHAR (2)      = NULL
    , @decisionCode     VARCHAR (20)  = NULL
    , @countyId         INT           = NULL
    , @replacementDays  INT           = NULL
    , @bondId           INT           = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspSearchBonds]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'Status=', @bondStatusCode, N', SearchLength=', LEN (@searchText), N', PageNumber=', @pageNumber, N', PageSize=', @pageSize, N', SortBy=', @sortBy, N', Desc=', @sortDescending);

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        IF @pageNumber < 1
        BEGIN
            ;THROW 50000, N'@pageNumber must be 1 or greater.', 1;
        END;

        IF @pageSize NOT BETWEEN 1 AND 500
        BEGIN
            ;THROW 50000, N'@pageSize must be between 1 and 500.', 1;
        END;

        IF @sortBy NOT IN (N'bondNumber', N'permitNumber', N'issuedBy', N'bondAmount', N'issueDate', N'status')
        BEGIN
            ;THROW 50000, N'@sortBy must be one of bondNumber, permitNumber, issuedBy, bondAmount, issueDate, status.', 1;
        END;

        DECLARE @search NVARCHAR (102) = CASE WHEN NULLIF (TRIM (@searchText), N'') IS NULL THEN NULL
                                              ELSE N'%' + TRIM (@searchText) + N'%' END;
        DECLARE @today DATE = CAST (SYSDATETIMEOFFSET () AT TIME ZONE 'Eastern Standard Time' AS DATE);

        SELECT b.bondId
             , b.bondNumber
             , b.permitId
             , p.permitNumber
             , p.commonName
             , b.issuedBy
             , b.bondAmount
             , b.bondTypeCode
             , b.actionTypeCode
             , b.issueDate
             , b.bondStatusCode
             , b.decisionCode
             , b.replacementDueDate
             , COUNT (*) OVER () AS totalCount
             , c.countyName
          FROM dbo.vwBond   AS b
          JOIN dbo.vwPermit AS p ON p.permitId = b.permitId
          JOIN dbo.vwCounty AS c ON c.countyId = p.countyId
         WHERE (@search IS NULL OR b.bondNumber LIKE @search OR b.issuedBy LIKE @search
                OR p.permitNumber LIKE @search OR p.commonName LIKE @search)
           AND (@bondStatusCode IS NULL OR b.bondStatusCode = @bondStatusCode)
           AND (@bondTypeCode IS NULL OR b.bondTypeCode = @bondTypeCode)
           AND (@decisionCode IS NULL OR b.decisionCode = @decisionCode)
           AND (@countyId IS NULL OR p.countyId = @countyId)
           AND (@bondId IS NULL OR b.bondId = @bondId)
           AND (@replacementDays IS NULL OR (b.bondStatusCode <> 'RELEASED' AND
                ((@replacementDays = -1 AND b.replacementDueDate < @today)
                 OR b.replacementDueDate BETWEEN @today AND DATEADD (DAY, CASE WHEN @replacementDays IN (30, 90) THEN @replacementDays END, @today))))
         ORDER BY CASE WHEN @sortBy = N'bondNumber' AND @sortDescending = 0 THEN b.bondNumber END ASC
                , CASE WHEN @sortBy = N'bondNumber' AND @sortDescending = 1 THEN b.bondNumber END DESC
                , CASE WHEN @sortBy = N'permitNumber' AND @sortDescending = 0 THEN p.permitNumber END ASC
                , CASE WHEN @sortBy = N'permitNumber' AND @sortDescending = 1 THEN p.permitNumber END DESC
                , CASE WHEN @sortBy = N'issuedBy' AND @sortDescending = 0 THEN b.issuedBy END ASC
                , CASE WHEN @sortBy = N'issuedBy' AND @sortDescending = 1 THEN b.issuedBy END DESC
                , CASE WHEN @sortBy = N'bondAmount' AND @sortDescending = 0 THEN b.bondAmount END ASC
                , CASE WHEN @sortBy = N'bondAmount' AND @sortDescending = 1 THEN b.bondAmount END DESC
                , CASE WHEN @sortBy = N'issueDate' AND @sortDescending = 0 THEN b.issueDate END ASC
                , CASE WHEN @sortBy = N'issueDate' AND @sortDescending = 1 THEN b.issueDate END DESC
                , CASE WHEN @sortBy = N'status' AND @sortDescending = 0 THEN b.bondStatusCode END ASC
                , CASE WHEN @sortBy = N'status' AND @sortDescending = 1 THEN b.bondStatusCode END DESC
                , b.bondId
        OFFSET (@pageNumber - 1) * @pageSize ROWS
         FETCH NEXT @pageSize ROWS ONLY;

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
    , @ObjectName  = N'uspSearchBonds'
    , @Description = N'One page of bonds filtered by text, status, type, decision, county or replacement deadline, with the total match count.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspSearchBonds TO applicationRole;
END;
GO
