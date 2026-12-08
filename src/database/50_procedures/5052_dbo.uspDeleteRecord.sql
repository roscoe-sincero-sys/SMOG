SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspDeleteRecord
Author:       SMOG development team
CreateDate:   2026-12-05
========================================================================================================================
Description:

Soft-deletes a permit, license, bond, violation, fee receipt, annual report or blast record, and records who did it and why in dbo.recordDeletion.

========================================================================================================================
Requirements and Key Dependencies:

dbo.permit, dbo.license, dbo.bond, dbo.violation, dbo.feeReceipt, dbo.annualReport, dbo.blastRecord, dbo.recordDeletion,
auth.udfActorCan

logs.uspStartExecutionLogging, logs.uspRecordExecutionError and logs.ExecutionLog, installed by
00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Needs the delete permission (requirements/RBAC.txt, permission 4) and a reason. Row-level security applies: a record
outside the caller's jurisdiction is "not found". A permit with active bonds, violations, receipts, reports or blast
records, and a license with active permits or receipts, cannot be deleted until those are. The reason is not written
to @KeyParameters or @Comments (free text); it is in dbo.recordDeletion.

To undo a deletion (DBA, db_owner): UPDATE the row's isDeleted back to 0 in its table. The audit trigger keeps the
original deletedBy and deletedDateUtc, and the dbo.recordDeletion row remains as the record that it happened.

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

exec dbo.uspDeleteRecord @appUserId = 3;

========================================================================================================================
Modification History:

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspDeleteRecord
      @entityType  VARCHAR (20)
    , @entityId    INT
    , @reason      NVARCHAR (500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 instrumentation. Boilerplate: copied verbatim from templates/procedure.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspDeleteRecord]')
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
    SET @KeyParameters = CONCAT (N'EntityType=', @entityType, N', EntityId=', @entityId, N', ReasonLength=', LEN (@reason));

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

        DECLARE @module VARCHAR (30) = CASE
            WHEN @entityType IN ('PERMIT', 'ANNUAL_REPORT', 'BLAST_RECORD') THEN 'permits'
            WHEN @entityType = 'LICENSE' THEN 'licenses'
            WHEN @entityType IN ('BOND', 'RECEIPT') THEN 'financials'
            WHEN @entityType = 'VIOLATION' THEN 'compliance' END;
        IF @module IS NULL
        BEGIN
            ;THROW 50103, N'Unknown record type.', 1;
        END;
        IF auth.udfActorCan (CONCAT (@module, '.delete')) = 0
        BEGIN
            ;THROW 50102, N'Your role does not permit deleting this type of record.', 1;
        END;

        SET @reason = NULLIF (TRIM (@reason), N'');
        IF @reason IS NULL OR LEN (@reason) < 5
        BEGIN
            ;THROW 50103, N'Give a reason for the deletion (at least 5 characters).', 1;
        END;

        DECLARE @label NVARCHAR (100) = NULL
              , @found BIT = 0;

        -- Each branch: find the row (row-level security hides rows outside the caller's jurisdiction, which then read as
        -- not found), refuse while it has records that depend on it, then set isDeleted. The table's audit trigger stamps
        -- deletedBy and deletedDateUtc.
        IF @entityType = 'PERMIT'
        BEGIN
            SELECT @label = COALESCE (permitNumber, commonName), @found = 1
              FROM dbo.permit WITH (UPDLOCK, HOLDLOCK) WHERE permitId = @entityId AND isDeleted = 0;
            IF @found = 0
            BEGIN
                ;THROW 50100, N'Permit not found.', 1;
            END;
            IF EXISTS (SELECT 1 FROM dbo.bond         WHERE permitId = @entityId AND isDeleted = 0)
               OR EXISTS (SELECT 1 FROM dbo.violation    WHERE permitId = @entityId AND isDeleted = 0)
               OR EXISTS (SELECT 1 FROM dbo.annualReport WHERE permitId = @entityId AND isDeleted = 0)
               OR EXISTS (SELECT 1 FROM dbo.blastRecord  WHERE permitId = @entityId AND isDeleted = 0)
               OR EXISTS (SELECT 1 FROM dbo.feeReceipt   WHERE permitId = @entityId AND isDeleted = 0)
            BEGIN
                ;THROW 50103, N'This permit still has bonds, violations, receipts, annual reports or blast records. Delete those first.', 1;
            END;
            UPDATE dbo.permit SET isDeleted = 1 WHERE permitId = @entityId AND isDeleted = 0;
        END
        ELSE IF @entityType = 'LICENSE'
        BEGIN
            SELECT @label = COALESCE (licenseNumber, companyName), @found = 1
              FROM dbo.license WITH (UPDLOCK, HOLDLOCK) WHERE licenseId = @entityId AND isDeleted = 0;
            IF @found = 0
            BEGIN
                ;THROW 50100, N'License not found.', 1;
            END;
            -- Permits outside the caller's jurisdiction count too: the check must not depend on what the caller can see.
            IF EXISTS (SELECT 1 FROM dbo.permit     WHERE licenseId = @entityId AND isDeleted = 0)
               OR EXISTS (SELECT 1 FROM dbo.feeReceipt WHERE licenseId = @entityId AND isDeleted = 0)
            BEGIN
                ;THROW 50103, N'This license still has permits or receipts. Delete or move those first.', 1;
            END;
            UPDATE dbo.license SET isDeleted = 1 WHERE licenseId = @entityId AND isDeleted = 0;
        END
        ELSE IF @entityType = 'BOND'
        BEGIN
            SELECT @label = bondNumber, @found = 1 FROM dbo.bond WITH (UPDLOCK, HOLDLOCK) WHERE bondId = @entityId AND isDeleted = 0;
            IF @found = 0
            BEGIN
                ;THROW 50100, N'Bond not found.', 1;
            END;
            UPDATE dbo.bond SET isDeleted = 1 WHERE bondId = @entityId AND isDeleted = 0;
        END
        ELSE IF @entityType = 'VIOLATION'
        BEGIN
            SELECT @label = violationNumber, @found = 1 FROM dbo.violation WITH (UPDLOCK, HOLDLOCK) WHERE violationId = @entityId AND isDeleted = 0;
            IF @found = 0
            BEGIN
                ;THROW 50100, N'Violation not found.', 1;
            END;
            UPDATE dbo.violation SET isDeleted = 1 WHERE violationId = @entityId AND isDeleted = 0;
        END
        ELSE IF @entityType = 'RECEIPT'
        BEGIN
            SELECT @label = receiptNumber, @found = 1 FROM dbo.feeReceipt WITH (UPDLOCK, HOLDLOCK) WHERE feeReceiptId = @entityId AND isDeleted = 0;
            IF @found = 0
            BEGIN
                ;THROW 50100, N'Receipt not found.', 1;
            END;
            UPDATE dbo.feeReceipt SET isDeleted = 1 WHERE feeReceiptId = @entityId AND isDeleted = 0;
        END
        ELSE IF @entityType = 'ANNUAL_REPORT'
        BEGIN
            SELECT @label = CONCAT (N'Annual report ', reportYear), @found = 1
              FROM dbo.annualReport WITH (UPDLOCK, HOLDLOCK) WHERE annualReportId = @entityId AND isDeleted = 0;
            IF @found = 0
            BEGIN
                ;THROW 50100, N'Annual report not found.', 1;
            END;
            UPDATE dbo.annualReport SET isDeleted = 1 WHERE annualReportId = @entityId AND isDeleted = 0;
        END
        ELSE IF @entityType = 'BLAST_RECORD'
        BEGIN
            SELECT @label = CONCAT (N'Blast ', CONVERT (NVARCHAR (16), blastLocalDateTime, 120)), @found = 1
              FROM dbo.blastRecord WITH (UPDLOCK, HOLDLOCK) WHERE blastRecordId = @entityId AND isDeleted = 0;
            IF @found = 0
            BEGIN
                ;THROW 50100, N'Blast record not found.', 1;
            END;
            UPDATE dbo.blastRecord SET isDeleted = 1 WHERE blastRecordId = @entityId AND isDeleted = 0;
        END
        ELSE
        BEGIN
            ;THROW 50103, N'Unknown record type.', 1;
        END;

        INSERT dbo.recordDeletion (entityType, entityId, entityLabel, reason, deletedByAppUserId)
        VALUES (@entityType, @entityId, @label, LEFT (@reason, 500), CAST (SESSION_CONTEXT (N'AppUserId') AS INT));

        SET @Comments = CONCAT (N'Deleted ', @entityType, N' ', @entityId, N'.');

        SELECT @label AS entityLabel;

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
    , @ObjectName  = N'uspDeleteRecord'
    , @Description = N'Soft-deletes a permit, license, bond, violation, fee receipt, annual report or blast record, and records who did it and why in dbo.recordDeletion.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspDeleteRecord TO applicationRole;
END;
GO
