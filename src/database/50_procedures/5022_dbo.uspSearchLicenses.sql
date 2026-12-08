SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspSearchLicenses
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

One page of licenses matching the search text and status, with the total match count, for the license grid.

========================================================================================================================
Requirements and Key Dependencies:

dbo.vwLicense, dbo.vwLicenseStatus

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspSearchLicenses;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspSearchLicenses
      @searchText         NVARCHAR (100) = NULL
    , @licenseStatusCode  VARCHAR (10)   = NULL
    , @pageNumber      INT           = 1
    , @pageSize        INT           = 25
    , @sortBy          NVARCHAR (30) = N'companyName'
    , @sortDescending  BIT           = 0
    , @appliedFrom      DATE          = NULL
    , @appliedThrough   DATE          = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspSearchLicenses]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'Status=', @licenseStatusCode, N', SearchLength=', LEN (@searchText), N', PageNumber=', @pageNumber, N', PageSize=', @pageSize, N', SortBy=', @sortBy, N', Desc=', @sortDescending);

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

        IF @sortBy NOT IN (N'licenseNumber', N'companyName', N'controlNumber', N'status', N'applicationDate', N'lastActionDate')
        BEGIN
            ;THROW 50000, N'@sortBy must be one of licenseNumber, companyName, controlNumber, status, applicationDate.', 1;
        END;

        DECLARE @search NVARCHAR (102) = CASE WHEN NULLIF (TRIM (@searchText), N'') IS NULL THEN NULL
                                              ELSE N'%' + TRIM (@searchText) + N'%' END;

        SELECT l.licenseId
             , l.licenseNumber
             , l.companyName
             , l.controlNumber
             , display.statusCode
             , display.statusName
             , l.applicationDate
             , l.applicationTypeCode
             , l.lastActionDate
             , COUNT (*) OVER () AS totalCount
          FROM dbo.vwLicense       AS l
          JOIN dbo.vwLicenseStatus AS s ON s.licenseStatusId = l.licenseStatusId
         CROSS APPLY (VALUES (CASE WHEN s.statusCode = 'EXPIRED' OR (s.statusCode = 'ISS' AND l.expirationDate < CAST (GETDATE () AS DATE))
                                   THEN 1 ELSE 0 END)) AS validity (isExpired)
         CROSS APPLY (VALUES (CASE WHEN l.isPaused = 1 THEN 'PAUSED' WHEN validity.isExpired = 1 THEN 'EXP' ELSE s.statusCode END,
                              CASE WHEN l.isPaused = 1 THEN N'Paused' WHEN validity.isExpired = 1 THEN N'Expired' ELSE s.statusName END)) AS display (statusCode, statusName)
         WHERE (@search IS NULL OR l.companyName LIKE @search OR l.licenseNumber LIKE @search
                OR CAST (l.controlNumber AS NVARCHAR (12)) LIKE @search)
           AND (@licenseStatusCode IS NULL OR display.statusCode = @licenseStatusCode)
           AND (@appliedFrom IS NULL OR l.applicationDate >= @appliedFrom)
           AND (@appliedThrough IS NULL OR l.applicationDate <= @appliedThrough)
         ORDER BY CASE WHEN @sortBy = N'licenseNumber' AND @sortDescending = 0 THEN l.licenseNumber END ASC
                , CASE WHEN @sortBy = N'lastActionDate' AND @sortDescending = 0 THEN l.lastActionDate END ASC
                , CASE WHEN @sortBy = N'lastActionDate' AND @sortDescending = 1 THEN l.lastActionDate END DESC
                , CASE WHEN @sortBy = N'licenseNumber' AND @sortDescending = 1 THEN l.licenseNumber END DESC
                , CASE WHEN @sortBy = N'companyName' AND @sortDescending = 0 THEN l.companyName END ASC
                , CASE WHEN @sortBy = N'companyName' AND @sortDescending = 1 THEN l.companyName END DESC
                , CASE WHEN @sortBy = N'controlNumber' AND @sortDescending = 0 THEN l.controlNumber END ASC
                , CASE WHEN @sortBy = N'controlNumber' AND @sortDescending = 1 THEN l.controlNumber END DESC
                , CASE WHEN @sortBy = N'status' AND @sortDescending = 0 THEN validity.isExpired END ASC
                , CASE WHEN @sortBy = N'status' AND @sortDescending = 1 THEN validity.isExpired END DESC
                , CASE WHEN @sortBy = N'status' AND @sortDescending = 0 THEN s.sortOrder END ASC
                , CASE WHEN @sortBy = N'status' AND @sortDescending = 1 THEN s.sortOrder END DESC
                , CASE WHEN @sortBy = N'applicationDate' AND @sortDescending = 0 THEN l.applicationDate END ASC
                , CASE WHEN @sortBy = N'applicationDate' AND @sortDescending = 1 THEN l.applicationDate END DESC
                , l.licenseId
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
    , @ObjectName  = N'uspSearchLicenses'
    , @Description = N'One page of licenses matching search text, status and application date range, with the total match count.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspSearchLicenses TO applicationRole;
END;
GO
