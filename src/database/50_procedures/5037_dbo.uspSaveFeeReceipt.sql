SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspSaveFeeReceipt
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Posts a fee or fine payment to the fiscal ledger, issuing a receipt number when none is given.

========================================================================================================================
Requirements and Key Dependencies:

dbo.feeReceipt, dbo.permit, dbo.identifierSequence, auth.udfActorCan

logs.uspStartExecutionLogging, logs.uspRecordExecutionError and logs.ExecutionLog, installed by
00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Idempotent on @submissionKey: a repeated submission returns the original receipt with isDuplicate = 1.

Fully instrumented (rule 8): a logs.ExecutionLog row is opened before the transaction and closed after the commit, the
row is re-created in the CATCH if a caller's rollback destroyed it, and a bare ;THROW; re-raises the original error
number. The boilerplate is copied from templates/procedure.sql; only the parameters, @KeyParameters, the work between
the ===== banners and @Comments differ.

Errors this procedure raises itself use THROW with a number the application branches on:
50100 = record not found or not visible to the caller (row-level security), 50101 = the record changed since it was
read, 50102 = the caller's role does not permit the action, 50103 = business rule rejected the request.

The acting user is SESSION_CONTEXT (N'AppUserId'), set read-only by the web application on every connection.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspSaveFeeReceipt ...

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
Description:	Added @submissionKey and the isDuplicate result column, so a resubmitted form cannot post a payment twice.
An explicit number in the generated format now moves dbo.identifierSequence past it.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC
Description:	Posting a receipt needs the insert permission instead of edit.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspSaveFeeReceipt
      @receiptNumber    VARCHAR (30)    = NULL
    , @receiptTypeCode  VARCHAR (20)
    , @amount           DECIMAL (12, 2)
    , @receivedDate     DATE            = NULL
    , @permitId         INT             = NULL
    , @licenseId        INT             = NULL
    , @notes            NVARCHAR (500)  = NULL
    , @submissionKey    UNIQUEIDENTIFIER = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 instrumentation. Boilerplate: copied verbatim from templates/procedure.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspSaveFeeReceipt]')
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

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'ReceiptType=', @receiptTypeCode, N', PermitId=', @permitId, N', LicenseId=', @licenseId);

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

        IF auth.udfActorCan ('financials.insert') = 0
        BEGIN
            ;THROW 50102, N'Your role does not permit posting receipts.', 1;
        END;

        SET @receivedDate = COALESCE (@receivedDate, CAST (GETDATE () AS DATE));

        -- A form submitted twice (double click, browser retry) carries the same @submissionKey: return the receipt the
        -- first submission posted instead of posting the payment again. UPDLOCK, HOLDLOCK holds the key range until
        -- commit, so two concurrent submissions cannot both miss.
        DECLARE @existingId     INT
              , @existingNumber VARCHAR (30);

        IF @submissionKey IS NOT NULL
        BEGIN
            SELECT @existingId     = feeReceiptId
                 , @existingNumber = receiptNumber
              FROM dbo.feeReceipt WITH (UPDLOCK, HOLDLOCK)
             WHERE submissionKey = @submissionKey
               AND isDeleted     = 0;
        END;

        IF @existingId IS NOT NULL
        BEGIN
            SET @Comments = CONCAT (N'Duplicate submission of receipt ', @existingId, N'; nothing posted.');

            SELECT @existingId AS feeReceiptId, @existingNumber AS receiptNumber, CAST (1 AS BIT) AS isDuplicate;
        END
        ELSE
        BEGIN
            IF @permitId IS NOT NULL AND NOT EXISTS
                (SELECT 1 FROM dbo.permit WITH (UPDLOCK, HOLDLOCK) WHERE permitId = @permitId AND isDeleted = 0)
            BEGIN
                ;THROW 50103, N'The selected permit is no longer available. Find another permit or remove the link.', 1;
            END;

            IF @licenseId IS NOT NULL AND NOT EXISTS
                (SELECT 1 FROM dbo.license WITH (UPDLOCK, HOLDLOCK) WHERE licenseId = @licenseId AND isDeleted = 0)
            BEGIN
                ;THROW 50103, N'The selected license is no longer available. Find another license or remove the link.', 1;
            END;

            IF @receiptNumber IS NULL
            BEGIN

                -- Draw the next value of CONCAT ('RCPT-', YEAR (@receivedDate)) from dbo.identifierSequence. HOLDLOCK makes the read-increment atomic, and the
                -- table is outside row-level security so every caller sees the same counter.
                DECLARE @seq INT;
                DECLARE @seqKey VARCHAR (20) = CONCAT ('RCPT-', YEAR (@receivedDate));

                IF NOT EXISTS (SELECT 1 FROM dbo.identifierSequence WITH (UPDLOCK, HOLDLOCK) WHERE sequenceKey = @seqKey AND isDeleted = 0)
                BEGIN
                    INSERT dbo.identifierSequence (sequenceKey, lastValue) VALUES (@seqKey, 0);
                END;

                UPDATE dbo.identifierSequence
                   SET @seq = lastValue = lastValue + 1
                 WHERE sequenceKey = @seqKey
                   AND isDeleted   = 0;

                SET @receiptNumber = CONCAT ('RCPT-', YEAR (@receivedDate), '-', RIGHT (CONCAT ('0000', @seq), 4));
            END;

            -- A number entered by hand or migrated in the generated format moves its counter past it, so the sequence never issues
            -- that number again (which would fail on the unique index and roll back the draw, every time).
            IF @receiptNumber LIKE 'RCPT-[0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9]'
            BEGIN
                DECLARE @bumpKey VARCHAR (20) = LEFT (@receiptNumber, 9)
                      , @bumpValue INT        = TRY_CAST (RIGHT (@receiptNumber, 4) AS INT);

                UPDATE dbo.identifierSequence WITH (UPDLOCK, HOLDLOCK)
                   SET lastValue = @bumpValue
                 WHERE sequenceKey = @bumpKey
                   AND isDeleted   = 0
                   AND lastValue   < @bumpValue;

                IF NOT EXISTS (SELECT 1 FROM dbo.identifierSequence WHERE sequenceKey = @bumpKey AND isDeleted = 0)
                BEGIN
                    INSERT dbo.identifierSequence (sequenceKey, lastValue) VALUES (@bumpKey, @bumpValue);
                END;
            END;

            INSERT dbo.feeReceipt (receiptNumber, receiptTypeCode, amount, receivedDate, permitId, licenseId, notes, submissionKey)
            VALUES (@receiptNumber, @receiptTypeCode, @amount, @receivedDate, @permitId, @licenseId, @notes, @submissionKey);

            SET @Comments = CONCAT (N'Posted receipt ', SCOPE_IDENTITY ());

            SELECT CAST (SCOPE_IDENTITY () AS INT) AS feeReceiptId, @receiptNumber AS receiptNumber, CAST (0 AS BIT) AS isDuplicate;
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
    , @ObjectName  = N'uspSaveFeeReceipt'
    , @Description = N'Posts a fee or fine payment to the fiscal ledger, issuing a receipt number when none is given.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspSaveFeeReceipt TO applicationRole;
END;
GO
