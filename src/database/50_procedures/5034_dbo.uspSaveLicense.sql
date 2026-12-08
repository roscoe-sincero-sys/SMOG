SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspSaveLicense
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Creates a license application or updates a license's company and identity information.

========================================================================================================================
Requirements and Key Dependencies:

dbo.license, dbo.licenseStatus, dbo.identifierSequence, dbo.workflowEvent, auth.udfActorCan

logs.uspStartExecutionLogging, logs.uspRecordExecutionError and logs.ExecutionLog, installed by
00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

@licenseNumber and @initialStatusCode are honoured on insert only, for migrated records, and only for an administrator.
A control number is issued from dbo.identifierSequence when none is supplied.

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

exec dbo.uspSaveLicense @companyName = N'Apex Drilling LLC';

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
Description:	@licenseNumber and @initialStatusCode (the migration path) now require canManageUsers. Added @submissionKey: a
repeated submission returns the license the first one created.
An explicit number in the generated format now moves dbo.identifierSequence past it.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC
Description:	Checks the insert permission to create and the update permission to change, instead of edit.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspSaveLicense
      @licenseId          INT             = NULL
    , @licenseNumber      VARCHAR (20)    = NULL
    , @initialStatusCode  VARCHAR (10)    = NULL
    , @companyName        NVARCHAR (200)
    , @controlNumber      INT             = NULL
    , @updateLicenseeSsn  BIT             = 0
    , @licenseeSsnCipher  VARBINARY (256) = NULL
    , @licenseeSsnLast4   CHAR (4)        = NULL
    , @federalTaxId       VARCHAR (20)    = NULL
    , @applicationDate    DATE            = NULL
    , @submissionKey      UNIQUEIDENTIFIER = NULL
    , @expirationDate     DATE            = NULL
    , @updateExpirationDate BIT           = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 instrumentation. Boilerplate: copied verbatim from templates/procedure.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspSaveLicense]')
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
    SET @KeyParameters = CONCAT (N'LicenseId=', @licenseId);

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
        IF auth.udfActorCan (IIF (@licenseId IS NULL, 'licenses.insert', 'licenses.update')) = 0
        BEGIN
            DECLARE @deniedMessage NVARCHAR (200) = IIF (@licenseId IS NULL, N'Your role does not permit creating licenses.', N'Your role does not permit changing licenses.');
            ;THROW 50102, @deniedMessage, 1;
        END;

        -- Supplying a number or a starting step is the data-migration path. It lets a record skip the approval workflow,
        -- so only an administrator (canManageUsers) may use it; everyone else creates records at the first step.
        IF @licenseId IS NULL
           AND (@licenseNumber IS NOT NULL OR COALESCE (@initialStatusCode, 'SUB') <> 'SUB')
           AND auth.udfActorCan ('manageUsers') = 0
        BEGIN
            ;THROW 50102, N'Only an administrator can create a license with a number or at a step other than Submission.', 1;
        END;

        DECLARE @actorId     INT = TRY_CAST (SESSION_CONTEXT (N'AppUserId') AS INT)
              , @isDuplicate BIT = 0;

        -- A repeated submission (same @submissionKey) returns the license the first one created.
        IF @licenseId IS NULL AND @submissionKey IS NOT NULL
        BEGIN
            SELECT @licenseId = licenseId, @isDuplicate = 1
              FROM dbo.license WITH (UPDLOCK, HOLDLOCK)
             WHERE submissionKey = @submissionKey
               AND isDeleted     = 0;
        END;

        IF @isDuplicate = 1
        BEGIN
            SET @Comments = CONCAT (N'Duplicate submission of license ', @licenseId, N'; nothing created.');
        END
        ELSE IF @licenseId IS NULL
        BEGIN
            SET @applicationDate = COALESCE (@applicationDate, CAST (GETDATE () AS DATE));
            IF @expirationDate < @applicationDate
            BEGIN
                ;THROW 50103, N'The expiration date must be on or after the application date.', 1;
            END;

            DECLARE @statusId INT = (SELECT licenseStatusId FROM dbo.licenseStatus
                                      WHERE statusCode = COALESCE (@initialStatusCode, 'SUB') AND isDeleted = 0
                                        AND statusCode NOT IN ('DENIED', 'WITHDRAWN', 'EXPIRED'));
            IF @statusId IS NULL
            BEGIN
                ;THROW 50103, N'Unknown license status.', 1;
            END;

            IF @controlNumber IS NULL
            BEGIN

                -- Draw the next value of 'CONTROL' from dbo.identifierSequence. HOLDLOCK makes the read-increment atomic, and the
                -- table is outside row-level security so every caller sees the same counter.
                DECLARE @ctrl INT;
                DECLARE @ctrlKey VARCHAR (20) = 'CONTROL';

                IF NOT EXISTS (SELECT 1 FROM dbo.identifierSequence WITH (UPDLOCK, HOLDLOCK) WHERE sequenceKey = @ctrlKey AND isDeleted = 0)
                BEGIN
                    INSERT dbo.identifierSequence (sequenceKey, lastValue) VALUES (@ctrlKey, (SELECT COALESCE (MAX (controlNumber), 19000) FROM dbo.license));
                END;

                UPDATE dbo.identifierSequence
                   SET @ctrl = lastValue = lastValue + 1
                 WHERE sequenceKey = @ctrlKey
                   AND isDeleted   = 0;

                SET @controlNumber = @ctrl;
            END;

            -- A number entered by hand or migrated in the generated format moves its counter past it, so the sequence never issues
            -- that number again (which would fail on the unique index and roll back the draw, every time).
            IF @licenseNumber LIKE 'SL-[0-9][0-9][0-9][0-9]'
            BEGIN
                DECLARE @bumpKey VARCHAR (20) = 'SL'
                      , @bumpValue INT        = TRY_CAST (RIGHT (@licenseNumber, 4) AS INT);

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

            INSERT dbo.license (licenseNumber, companyName, controlNumber, licenseeSsnCipher, licenseeSsnLast4, federalTaxId,
                                licenseStatusId, applicationDate, expirationDate, lastActionDate, submissionKey)
            VALUES (@licenseNumber, @companyName, @controlNumber, @licenseeSsnCipher, @licenseeSsnLast4, @federalTaxId,
                    @statusId, @applicationDate, @expirationDate, @applicationDate, @submissionKey);

            SET @licenseId = SCOPE_IDENTITY ();

            INSERT dbo.workflowEvent (entityType, entityId, fromStatusCode, toStatusCode, actorAppUserId, comment)
            VALUES ('LICENSE', @licenseId, NULL, COALESCE (@initialStatusCode, 'SUB'), @actorId, N'License record created.');

            SET @Comments = CONCAT (N'Created license ', @licenseId);
        END
        ELSE
        BEGIN
            IF EXISTS (SELECT 1 FROM dbo.license WITH (UPDLOCK, HOLDLOCK)
                        WHERE licenseId = @licenseId AND isDeleted = 0
                          AND CASE WHEN @updateExpirationDate = 1 THEN @expirationDate ELSE expirationDate END
                               < COALESCE (@applicationDate, applicationDate))
            BEGIN
                ;THROW 50103, N'The expiration date must be on or after the application date.', 1;
            END;

            UPDATE dbo.license
               SET companyName       = @companyName
                 , controlNumber     = COALESCE (@controlNumber, controlNumber)
                 , licenseeSsnCipher = CASE WHEN @updateLicenseeSsn = 1 THEN @licenseeSsnCipher ELSE licenseeSsnCipher END
                 , licenseeSsnLast4  = CASE WHEN @updateLicenseeSsn = 1 THEN @licenseeSsnLast4  ELSE licenseeSsnLast4  END
                 , federalTaxId      = @federalTaxId
                 , applicationDate   = COALESCE (@applicationDate, applicationDate)
                 , expirationDate    = CASE WHEN @updateExpirationDate = 1 THEN @expirationDate ELSE expirationDate END
             WHERE licenseId = @licenseId
               AND isDeleted = 0;

            IF @@ROWCOUNT = 0
            BEGIN
                ;THROW 50100, N'License not found.', 1;
            END;

            SET @Comments = CONCAT (N'Updated license ', @licenseId);
        END;

        IF @isDuplicate = 0
        BEGIN
            EXEC auth.uspRecordRecentChange @entityType = 'LICENSE', @entityId = @licenseId;
        END;

        SELECT @licenseId AS licenseId;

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
    , @ObjectName  = N'uspSaveLicense'
    , @Description = N'Creates a license application or updates a license''s company and identity information.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspSaveLicense TO applicationRole;
END;
GO
