SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspSaveViolation
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Issues a notice of violation against a permit, or updates one, issuing a notice number when none is given.

========================================================================================================================
Requirements and Key Dependencies:

dbo.violation, dbo.permit, dbo.identifierSequence, auth.udfActorCan

logs.uspStartExecutionLogging, logs.uspRecordExecutionError and logs.ExecutionLog, installed by
00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

@violationNumber and @initialStatusCode are honoured on insert only, for migrated records, and only for an administrator.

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

exec dbo.uspSaveViolation ...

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
Description:	@violationNumber and @initialStatusCode (the migration path) now require canManageUsers. Added @submissionKey: a
repeated submission returns the notice the first one issued.
An explicit number in the generated format now moves dbo.identifierSequence past it.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC
Description:	Checks the insert permission to create and the update permission to change, instead of edit.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspSaveViolation
      @violationId      INT             = NULL
    , @violationNumber  VARCHAR (30)    = NULL
    , @permitId         INT
    , @reason           NVARCHAR (1000)
    , @penaltyAmount    DECIMAL (10, 2) = 0
    , @issuedDate       DATE            = NULL
    , @dueDate          DATE            = NULL
    , @initialStatusCode VARCHAR (20)   = NULL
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
                                                    , N'[dbo].[uspSaveViolation]')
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
    SET @KeyParameters = CONCAT (N'ViolationId=', @violationId, N', PermitId=', @permitId);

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

        -- requirements/RBAC.txt: creating and changing are separate permissions.
        IF auth.udfActorCan (IIF (@violationId IS NULL, 'compliance.insert', 'compliance.update')) = 0
        BEGIN
            DECLARE @deniedMessage NVARCHAR (200) = IIF (@violationId IS NULL, N'Your role does not permit creating violations.', N'Your role does not permit changing violations.');
            ;THROW 50102, @deniedMessage, 1;
        END;

        -- Supplying a number or a starting step is the data-migration path. It lets a record skip the approval workflow,
        -- so only an administrator (canManageUsers) may use it; everyone else creates records at the first step.
        IF @violationId IS NULL
           AND (@violationNumber IS NOT NULL OR COALESCE (@initialStatusCode, 'INVESTIGATED') <> 'INVESTIGATED')
           AND auth.udfActorCan ('manageUsers') = 0
        BEGIN
            ;THROW 50102, N'Only an administrator can create a violation with a number or an initial status.', 1;
        END;

        SET @issuedDate = COALESCE (@issuedDate, CAST (GETDATE () AS DATE));

        IF NOT EXISTS (SELECT 1 FROM dbo.permit WHERE permitId = @permitId AND isDeleted = 0)
        BEGIN
            ;THROW 50100, N'Permit not found.', 1;
        END;

        DECLARE @isDuplicate BIT = 0;

        -- A repeated submission (same @submissionKey) returns the notice the first one issued.
        IF @violationId IS NULL AND @submissionKey IS NOT NULL
        BEGIN
            SELECT @violationId = violationId, @violationNumber = violationNumber, @isDuplicate = 1
              FROM dbo.violation WITH (UPDLOCK, HOLDLOCK)
             WHERE submissionKey = @submissionKey
               AND isDeleted     = 0;
        END;

        IF @isDuplicate = 1
        BEGIN
            SET @Comments = CONCAT (N'Duplicate submission of violation ', @violationId, N'; nothing issued.');
        END
        ELSE IF @violationId IS NULL
        BEGIN
            IF @violationNumber IS NULL
            BEGIN

                -- Draw the next value of CONCAT ('NV-MP-', RIGHT (YEAR (@issuedDate), 2)) from dbo.identifierSequence. HOLDLOCK makes the read-increment atomic, and the
                -- table is outside row-level security so every caller sees the same counter.
                DECLARE @seq INT;
                DECLARE @seqKey VARCHAR (20) = CONCAT ('NV-MP-', RIGHT (YEAR (@issuedDate), 2));

                IF NOT EXISTS (SELECT 1 FROM dbo.identifierSequence WITH (UPDLOCK, HOLDLOCK) WHERE sequenceKey = @seqKey AND isDeleted = 0)
                BEGIN
                    INSERT dbo.identifierSequence (sequenceKey, lastValue) VALUES (@seqKey, 0);
                END;

                UPDATE dbo.identifierSequence
                   SET @seq = lastValue = lastValue + 1
                 WHERE sequenceKey = @seqKey
                   AND isDeleted   = 0;

                SET @violationNumber = CONCAT ('NV-MP-', RIGHT (YEAR (@issuedDate), 2), '-', RIGHT (CONCAT ('000', @seq), 3));
            END;

            -- A number entered by hand or migrated in the generated format moves its counter past it, so the sequence never issues
            -- that number again (which would fail on the unique index and roll back the draw, every time).
            IF @violationNumber LIKE 'NV-MP-[0-9][0-9]-[0-9][0-9][0-9]'
            BEGIN
                DECLARE @bumpKey VARCHAR (20) = LEFT (@violationNumber, 8)
                      , @bumpValue INT        = TRY_CAST (RIGHT (@violationNumber, 3) AS INT);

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

            INSERT dbo.violation (violationNumber, permitId, reason, penaltyAmount, issuedDate, dueDate, violationStatusCode,
                                  resolvedDate, submissionKey)
            VALUES (@violationNumber, @permitId, @reason, @penaltyAmount, @issuedDate, @dueDate,
                    COALESCE (@initialStatusCode, 'INVESTIGATED'),
                    CASE WHEN @initialStatusCode = 'RESOLVED' THEN @dueDate END, @submissionKey);

            SET @violationId = SCOPE_IDENTITY ();
            SET @Comments = CONCAT (N'Issued violation ', @violationId);
        END
        ELSE
        BEGIN
            UPDATE dbo.violation
               SET permitId      = @permitId
                 , reason        = @reason
                 , penaltyAmount = @penaltyAmount
                 , issuedDate    = @issuedDate
                 , dueDate       = @dueDate
             WHERE violationId = @violationId
               AND isDeleted   = 0;

            IF @@ROWCOUNT = 0
            BEGIN
                ;THROW 50100, N'Violation not found.', 1;
            END;

            SET @Comments = CONCAT (N'Updated violation ', @violationId);
        END;

        SELECT @violationId AS violationId, @violationNumber AS violationNumber;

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
    , @ObjectName  = N'uspSaveViolation'
    , @Description = N'Issues a notice of violation against a permit, or updates one, issuing a notice number when none is given.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspSaveViolation TO applicationRole;
END;
GO
