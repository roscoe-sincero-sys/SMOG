SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspGetFeeReceipts
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

The most recent fee receipts on the fiscal ledger.

========================================================================================================================
Requirements and Key Dependencies:

dbo.vwFeeReceipt, dbo.vwPermit, dbo.vwLicense

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspGetFeeReceipts;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspGetFeeReceipts
      @top INT = 100
    , @searchText       NVARCHAR (100) = NULL
    , @receiptTypeCode  VARCHAR (20)   = NULL
    , @receiptStatusCode VARCHAR (20)  = NULL
    , @receivedFrom     DATE           = NULL
    , @receivedThrough  DATE           = NULL
    , @feeReceiptId     INT            = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspGetFeeReceipts]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'Top=', @top, N', FeeReceiptId=', @feeReceiptId);

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        DECLARE @search NVARCHAR (102) = CASE WHEN NULLIF (TRIM (@searchText), N'') IS NULL THEN NULL
                                              ELSE N'%' + TRIM (@searchText) + N'%' END;

        SELECT TOP (@top)
               r.feeReceiptId
             , r.receiptNumber
             , r.receiptTypeCode
             , r.amount
             , r.receivedDate
             , r.receiptStatusCode
             , r.permitId
             , p.permitNumber
             , p.commonName AS permitName
             , c.countyName AS permitCounty
             , r.licenseId
             , l.licenseNumber
             , l.companyName AS licenseCompany
             , l.controlNumber AS licenseControlNumber
             , r.notes
             , COUNT (*) OVER () AS totalMatches
          FROM dbo.vwFeeReceipt   AS r
          LEFT JOIN dbo.vwPermit  AS p ON p.permitId  = r.permitId
          LEFT JOIN dbo.vwCounty  AS c ON c.countyId  = p.countyId
          LEFT JOIN dbo.vwLicense AS l ON l.licenseId = r.licenseId
         WHERE (@search IS NULL OR r.receiptNumber LIKE @search OR p.permitNumber LIKE @search OR l.licenseNumber LIKE @search
                OR p.commonName LIKE @search OR l.companyName LIKE @search)
           AND (@receiptTypeCode IS NULL OR r.receiptTypeCode = @receiptTypeCode)
           AND (@receiptStatusCode IS NULL OR r.receiptStatusCode = @receiptStatusCode)
           AND (@receivedFrom IS NULL OR r.receivedDate >= @receivedFrom)
           AND (@receivedThrough IS NULL OR r.receivedDate <= @receivedThrough)
           AND (@feeReceiptId IS NULL OR r.feeReceiptId = @feeReceiptId)
         ORDER BY r.receivedDate DESC, r.feeReceiptId DESC;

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
    , @ObjectName  = N'uspGetFeeReceipts'
    , @Description = N'Fiscal receipts matching text, receipt type, status or date range, or a single receipt by ID, with linked record labels.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspGetFeeReceipts TO applicationRole;
END;
GO
