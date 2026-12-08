SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspUpdateFeeReceiptLinks
Author:       SMOG development team
CreateDate:   2026-12-06
========================================================================================================================
Description:

Corrects the permit and license links on an existing fiscal receipt. Only the relationship columns are updated.

========================================================================================================================
Requirements and Key Dependencies:

dbo.feeReceipt, dbo.permit, dbo.license, auth.udfActorCan, and auth.rowAccessPolicy.
logs.uspStartExecutionLogging, logs.uspRecordExecutionError and logs.ExecutionLog.

========================================================================================================================
Notes:

The receipt and any newly selected record must be visible to the caller. Deleting and relinking both check the
linked records under locks. A stale submission cannot replace a competing edit. Replaying an already-saved
correction succeeds without updating the row again. The execution log records the previous and new link IDs.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspUpdateFeeReceiptLinks @feeReceiptId = 1, @permitId = 2, @licenseId = NULL,
    @originalPermitId = 1, @originalLicenseId = NULL;

========================================================================================================================
Modification History:

Date:       2026-12-06
Author:     SMOG development team
Description: Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspUpdateFeeReceiptLinks
      @feeReceiptId       INT
    , @permitId           INT
    , @licenseId          INT
    , @originalPermitId   INT
    , @originalLicenseId  INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 instrumentation. Boilerplate: copied verbatim from templates/procedure.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspUpdateFeeReceiptLinks]')
          , @StartTimeUtc   DATETIME2 (3)  = SYSUTCDATETIME ()
          , @EndTimeUtc     DATETIME2 (3)  = NULL
          , @ExecutionId    BIGINT         = NULL
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @Comments       NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    SET @KeyParameters = CONCAT (N'FeeReceiptId=', @feeReceiptId);

    BEGIN TRY

        EXEC logs.uspStartExecutionLogging
              @ProcedureName          = @ProcName
            , @KeyParameters          = @KeyParameters
            , @StartDateUtc           = @StartTimeUtc
            , @ReCreatedAfterRollback = 0
            , @ExecutionLogId         = @ExecutionId OUTPUT;

        BEGIN TRANSACTION;

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        IF auth.udfActorCan ('financials.update') = 0
        BEGIN
            ;THROW 50102, N'Your role does not permit editing receipt links.', 1;
        END;

        -- Lock newly selected records before changing the receipt so they cannot be deleted in between.
        IF @permitId IS NOT NULL AND @permitId IS DISTINCT FROM @originalPermitId AND NOT EXISTS
            (SELECT 1 FROM dbo.permit WITH (UPDLOCK, HOLDLOCK) WHERE permitId = @permitId AND isDeleted = 0)
        BEGIN
            ;THROW 50103, N'The selected permit is no longer available. Find another permit or remove the link.', 1;
        END;

        IF @licenseId IS NOT NULL AND @licenseId IS DISTINCT FROM @originalLicenseId AND NOT EXISTS
            (SELECT 1 FROM dbo.license WITH (UPDLOCK, HOLDLOCK) WHERE licenseId = @licenseId AND isDeleted = 0)
        BEGIN
            ;THROW 50103, N'The selected license is no longer available. Find another license or remove the link.', 1;
        END;

        DECLARE @receiptNumber     VARCHAR (30)
              , @previousPermitId  INT
              , @previousLicenseId INT
              , @changed           BIT = 0;

        SELECT @receiptNumber     = receiptNumber
             , @previousPermitId  = permitId
             , @previousLicenseId = licenseId
          FROM dbo.feeReceipt WITH (UPDLOCK, HOLDLOCK)
         WHERE feeReceiptId = @feeReceiptId
           AND isDeleted = 0;

        IF @receiptNumber IS NULL
        BEGIN
            ;THROW 50100, N'Receipt not found.', 1;
        END;

        IF @previousPermitId IS DISTINCT FROM @permitId OR @previousLicenseId IS DISTINCT FROM @licenseId
        BEGIN
            IF @previousPermitId IS DISTINCT FROM @originalPermitId OR @previousLicenseId IS DISTINCT FROM @originalLicenseId
            BEGIN
                ;THROW 50101, N'The receipt links changed after you opened this page.', 1;
            END;

            UPDATE dbo.feeReceipt
               SET permitId  = @permitId
                 , licenseId = @licenseId
             WHERE feeReceiptId = @feeReceiptId
               AND isDeleted = 0;

            SET @changed = 1;
            SET @Comments = CONCAT (N'Permit from ', COALESCE (CONVERT (VARCHAR (12), @previousPermitId), 'none')
                , N' to ', COALESCE (CONVERT (VARCHAR (12), @permitId), 'none')
                , N'. License from ', COALESCE (CONVERT (VARCHAR (12), @previousLicenseId), 'none')
                , N' to ', COALESCE (CONVERT (VARCHAR (12), @licenseId), 'none'), N'.');
        END
        ELSE
        BEGIN
            SET @Comments = N'Receipt links already current.';
        END;

        -- =========================================================================================
        -- ===== End of the procedure's own work. ===================================================
        -- =========================================================================================

        IF @@TRANCOUNT > 0
        BEGIN
            COMMIT TRANSACTION;
        END;

        SET @EndTimeUtc = SYSUTCDATETIME ();

        IF @ExecutionId IS NOT NULL
        BEGIN
            UPDATE logs.ExecutionLog
               SET EndDateUtc           = @EndTimeUtc
                 , ElapsedMilliseconds  = CAST (LEAST (DATEDIFF_BIG (MILLISECOND, @StartTimeUtc, @EndTimeUtc)
                                                     , CAST (2147483647 AS BIGINT)) AS INT)
                 , Successful           = 1
                 , Comments             = @Comments
                 , modifiedBy      = ORIGINAL_LOGIN ()
                 , modifiedDateUtc = @EndTimeUtc
             WHERE ExecutionLogId = @ExecutionId;
        END;

        SELECT @receiptNumber AS receiptNumber
             , @previousPermitId AS previousPermitId
             , @previousLicenseId AS previousLicenseId
             , @changed AS changed;

    END TRY
    BEGIN CATCH

        SELECT @ErrorNumber = ERROR_NUMBER ()
             , @ErrorProc   = ERROR_PROCEDURE ()
             , @ErrorLine   = ERROR_LINE ()
             , @ErrorMsg    = ERROR_MESSAGE ()
                            + N' (error '  + CAST (ERROR_NUMBER () AS NVARCHAR (11))
                            + N', line '   + CAST (ERROR_LINE ()   AS NVARCHAR (11)) + N')';

        IF XACT_STATE () <> 0
        BEGIN
            ROLLBACK TRANSACTION;
        END;

        BEGIN TRY
            IF @ExecutionId IS NULL
               OR NOT EXISTS (SELECT 1
                                FROM logs.ExecutionLog
                               WHERE ExecutionLogId = @ExecutionId)
            BEGIN
                EXEC logs.uspStartExecutionLogging
                      @ProcedureName          = @ProcName
                    , @KeyParameters          = @KeyParameters
                    , @StartDateUtc           = @StartTimeUtc
                    , @ReCreatedAfterRollback = 1
                    , @ExecutionLogId         = @ExecutionId OUTPUT;
            END;
        END TRY
        BEGIN CATCH
            SET @ExecutionId = NULL;
        END CATCH;

        EXEC logs.uspRecordExecutionError
              @ProcedureName   = @ProcName
            , @KeyParameters   = @KeyParameters
            , @ExecutionLogId  = @ExecutionId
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
    , @ObjectName  = N'uspUpdateFeeReceiptLinks'
    , @Description = N'Corrects the permit and license links of a visible fee receipt and records the previous and new IDs.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspUpdateFeeReceiptLinks TO applicationRole;
END;
GO
