SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspSearchPermits
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

One page of permits matching the search text and filters, with the total match count, for the permit grid.

========================================================================================================================
Requirements and Key Dependencies:

dbo.vwPermit, dbo.vwCounty, dbo.vwPermitStatus, dbo.vwLicense

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

@sortBy is whitelisted; one CASE per sortable column and direction, so no dynamic SQL.

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspSearchPermits;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspSearchPermits
      @searchText        NVARCHAR (100) = NULL
    , @permitStatusCode  VARCHAR (10)   = NULL
    , @countyId          INT            = NULL
    , @permitTypeCode    CHAR (2)       = NULL
    , @pageNumber      INT           = 1
    , @pageSize        INT           = 25
    , @sortBy          NVARCHAR (30) = N'commonName'
    , @sortDescending  BIT           = 0
    , @reviewerAppUserId INT          = NULL
    , @expirationDays   INT          = NULL
    , @recordView       VARCHAR (12) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspSearchPermits]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'Status=', @permitStatusCode, N', CountyId=', @countyId, N', Type=', @permitTypeCode, N', SearchLength=', LEN (@searchText), N', PageNumber=', @pageNumber, N', PageSize=', @pageSize, N', SortBy=', @sortBy, N', Desc=', @sortDescending);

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

        IF @sortBy NOT IN (N'permitNumber', N'commonName', N'countyName', N'licenseNumber', N'status', N'expirationDate')
        BEGIN
            ;THROW 50000, N'@sortBy must be one of permitNumber, commonName, countyName, licenseNumber, status, expirationDate.', 1;
        END;

        DECLARE @search NVARCHAR (102) = CASE WHEN NULLIF (TRIM (@searchText), N'') IS NULL THEN NULL
                                              ELSE N'%' + TRIM (@searchText) + N'%' END;
        DECLARE @today DATE = CAST (SYSDATETIMEOFFSET () AT TIME ZONE 'Eastern Standard Time' AS DATE);

        SELECT p.permitId
             , p.permitNumber
             , p.commonName
             , p.permitTypeCode
             , c.countyName
             , l.licenseId
             , l.licenseNumber
             , display.statusCode
             , display.statusName
             , p.expirationDate
             , p.actualEndDate
             , p.applicationTypeCode
             , COUNT (*) OVER () AS totalCount
             , u.displayName AS reviewerName
          FROM dbo.vwPermit       AS p
          JOIN dbo.vwCounty       AS c ON c.countyId = p.countyId
          JOIN dbo.vwPermitStatus AS s ON s.permitStatusId = p.permitStatusId
          LEFT JOIN dbo.vwLicense AS l ON l.licenseId = p.licenseId
          LEFT JOIN auth.appUser  AS u ON u.appUserId = p.reviewerAppUserId AND u.isDeleted = 0
         CROSS APPLY (VALUES (CASE WHEN p.isPaused = 1 THEN 'PAUSED' ELSE s.statusCode END,
                              CASE WHEN p.isPaused = 1 THEN N'Paused' ELSE s.statusName END)) AS display (statusCode, statusName)
         CROSS APPLY (VALUES (COALESCE (p.actualEndDate, p.expirationDate),
                              CASE WHEN s.statusCode IN ('ISS', 'EXPIRED', 'TERMINATED', 'REPLACED') THEN 'terms' ELSE 'applications' END))
              AS recordInfo (endDate, recordView)
         WHERE (@search IS NULL OR p.commonName LIKE @search OR p.permitNumber LIKE @search
                OR p.npdesNumber LIKE @search OR l.licenseNumber LIKE @search OR l.companyName LIKE @search)
           AND (@permitStatusCode IS NULL OR display.statusCode = @permitStatusCode)
           AND (@recordView IS NULL OR @recordView = recordInfo.recordView)
           AND (@countyId IS NULL OR p.countyId = @countyId)
           AND (@permitTypeCode IS NULL OR p.permitTypeCode = @permitTypeCode)
           AND (@reviewerAppUserId IS NULL OR p.reviewerAppUserId = @reviewerAppUserId
                OR (@reviewerAppUserId = -1 AND p.reviewerAppUserId IS NULL))
           AND (@expirationDays IS NULL
                OR (@expirationDays = -1 AND (s.statusCode = 'EXPIRED' OR (s.statusCode = 'ISS' AND recordInfo.endDate < @today)))
                OR (s.statusCode = 'ISS' AND recordInfo.endDate BETWEEN @today
                    AND DATEADD (DAY, CASE WHEN @expirationDays IN (15, 30, 90, 180) THEN @expirationDays END, @today)))
         ORDER BY CASE WHEN @sortBy = N'permitNumber' AND @sortDescending = 0 THEN p.permitNumber END ASC
                , CASE WHEN @sortBy = N'permitNumber' AND @sortDescending = 1 THEN p.permitNumber END DESC
                , CASE WHEN @sortBy = N'commonName' AND @sortDescending = 0 THEN p.commonName END ASC
                , CASE WHEN @sortBy = N'commonName' AND @sortDescending = 1 THEN p.commonName END DESC
                , CASE WHEN @sortBy = N'countyName' AND @sortDescending = 0 THEN c.countyName END ASC
                , CASE WHEN @sortBy = N'countyName' AND @sortDescending = 1 THEN c.countyName END DESC
                , CASE WHEN @sortBy = N'licenseNumber' AND @sortDescending = 0 THEN l.licenseNumber END ASC
                , CASE WHEN @sortBy = N'licenseNumber' AND @sortDescending = 1 THEN l.licenseNumber END DESC
                , CASE WHEN @sortBy = N'status' AND @sortDescending = 0 THEN s.sortOrder END ASC
                , CASE WHEN @sortBy = N'status' AND @sortDescending = 1 THEN s.sortOrder END DESC
                , CASE WHEN @sortBy = N'expirationDate' AND @sortDescending = 0 THEN recordInfo.endDate END ASC
                , CASE WHEN @sortBy = N'expirationDate' AND @sortDescending = 1 THEN recordInfo.endDate END DESC
                , p.permitId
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
    , @ObjectName  = N'uspSearchPermits'
    , @Description = N'One page of permits matching the search text and filters, with the total match count, for the permit grid.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspSearchPermits TO applicationRole;
END;
GO
