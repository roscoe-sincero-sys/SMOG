SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspSavePermit
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Creates a permit application or updates a permit's general, site and owner information.

========================================================================================================================
Requirements and Key Dependencies:

dbo.permit, dbo.permitStatus, dbo.workflowEvent, auth.udfActorCan

logs.uspStartExecutionLogging, logs.uspRecordExecutionError and logs.ExecutionLog, installed by
00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

@permitNumber and @initialStatusCode are honoured on insert only, so records migrated from the legacy system keep their
numbers and steps; only an administrator may supply them. New applications start at Submission with no number; the
number is generated at FY ID Generation.
The SSN arrives already encrypted by the application; @updateOwnerSsn = 0 leaves the stored value untouched.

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

exec dbo.uspSavePermit @commonName = N'NEW PIT', @permitTypeCode = 'SP', @countyId = 1;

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
Description:	@permitNumber and @initialStatusCode (the migration path) now require canManageUsers, so an editor cannot
create a permit that skips the approval workflow. Added @submissionKey: a repeated submission returns the permit the
first one created.
An explicit number in the generated format now moves dbo.identifierSequence past it.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC
Description:	Checks the insert permission to create and the update permission to change, instead of edit.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspSavePermit
      @permitId               INT             = NULL
    , @permitNumber           VARCHAR (20)    = NULL
    , @initialStatusCode      VARCHAR (10)    = NULL
    , @commonName             NVARCHAR (200)
    , @permitTypeCode         CHAR (2)
    , @licenseId              INT             = NULL
    , @countyId               INT
    , @reviewerAppUserId      INT             = NULL
    , @acreage                DECIMAL (10, 2) = NULL
    , @npdesNumber            VARCHAR (20)    = NULL
    , @sicCode                VARCHAR (4)     = NULL
    , @effectiveDate          DATE            = NULL
    , @expirationDate         DATE            = NULL
    , @latitude               DECIMAL (9, 6)  = NULL
    , @longitude              DECIMAL (9, 6)  = NULL
    , @ownerFirstName         NVARCHAR (100)  = NULL
    , @ownerLastName          NVARCHAR (100)  = NULL
    , @updateOwnerSsn         BIT             = 0
    , @ownerSsnCipher         VARBINARY (256) = NULL
    , @ownerSsnLast4          CHAR (4)        = NULL
    , @federalTaxId           VARCHAR (20)    = NULL
    , @wetlandAcres           DECIMAL (10, 2) = NULL
    , @blastingRequired       BIT             = 0
    , @reforestationRequired  BIT             = 0
    , @bondRatePerAcre        DECIMAL (10, 2) = 1250.00
    , @submissionKey          UNIQUEIDENTIFIER = NULL
    , @applicationReceivedDate DATE           = NULL
    , @updateApplicationReceivedDate BIT      = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 instrumentation. Boilerplate: copied verbatim from templates/procedure.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspSavePermit]')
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
    SET @KeyParameters = CONCAT (N'PermitId=', @permitId, N', CountyId=', @countyId, N', Type=', @permitTypeCode, N', LicenseId=', @licenseId);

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
        IF auth.udfActorCan (IIF (@permitId IS NULL, 'permits.insert', 'permits.update')) = 0
        BEGIN
            DECLARE @deniedMessage NVARCHAR (200) = IIF (@permitId IS NULL, N'Your role does not permit creating permits.', N'Your role does not permit changing permits.');
            ;THROW 50102, @deniedMessage, 1;
        END;

        -- Supplying a number or a starting step is the data-migration path. It lets a record skip the approval workflow,
        -- so only an administrator (canManageUsers) may use it; everyone else creates records at the first step.
        IF @permitId IS NULL
           AND (@permitNumber IS NOT NULL OR COALESCE (@initialStatusCode, 'SUB') <> 'SUB')
           AND auth.udfActorCan ('manageUsers') = 0
        BEGIN
            ;THROW 50102, N'Only an administrator can create a permit with a number or at a step other than Submission.', 1;
        END;

        IF @expirationDate IS NOT NULL AND @effectiveDate IS NOT NULL AND @expirationDate <= @effectiveDate
           AND NOT EXISTS (SELECT 1 FROM dbo.permit
                            WHERE permitId = @permitId AND isDeleted = 0 AND actualEndDate > @expirationDate AND actualEndDate >= @effectiveDate)
        BEGIN
            ;THROW 50103, N'The expiration date must be after the effective date.', 1;
        END;

        DECLARE @actorId     INT = TRY_CAST (SESSION_CONTEXT (N'AppUserId') AS INT)
              , @isDuplicate BIT = 0;

        -- A form submitted twice (double click, browser retry) carries the same @submissionKey: return the permit the
        -- first submission created instead of creating another. UPDLOCK, HOLDLOCK holds the key range until commit.
        IF @permitId IS NULL AND @submissionKey IS NOT NULL
        BEGIN
            SELECT @permitId = permitId, @isDuplicate = 1
              FROM dbo.permit WITH (UPDLOCK, HOLDLOCK)
             WHERE submissionKey = @submissionKey
               AND isDeleted     = 0;
        END;

        IF @isDuplicate = 0 AND @applicationReceivedDate > CAST (SYSDATETIMEOFFSET () AT TIME ZONE 'Eastern Standard Time' AS DATE)
        BEGIN
            ;THROW 50103, N'The application received date cannot be in the future.', 1;
        END;

        IF @isDuplicate = 0 AND @updateApplicationReceivedDate = 1
           AND EXISTS (SELECT 1 FROM dbo.workflowEvent AS e
                        WHERE e.entityType = 'PERMIT' AND e.entityId = @permitId AND e.isDeleted = 0
                          AND e.fromStatusCode IS NOT NULL AND e.toStatusCode IN ('ISS', 'DENIED', 'WITHDRAWN')
                          AND @applicationReceivedDate > CAST (e.occurredUtc AT TIME ZONE 'UTC' AT TIME ZONE 'Eastern Standard Time' AS DATE))
        BEGIN
            ;THROW 50103, N'The application received date must be on or before the issue or closure date.', 1;
        END;

        IF @isDuplicate = 1
        BEGIN
            SET @Comments = CONCAT (N'Duplicate submission of permit ', @permitId, N'; nothing created.');
        END
        ELSE IF @permitId IS NULL
        BEGIN
            DECLARE @statusId INT = (SELECT permitStatusId FROM dbo.permitStatus
                                      WHERE statusCode = COALESCE (@initialStatusCode, 'SUB') AND isDeleted = 0
                                        AND statusCode NOT IN ('DENIED', 'WITHDRAWN', 'EXPIRED', 'TERMINATED', 'REPLACED'));
            IF @statusId IS NULL
            BEGIN
                ;THROW 50103, N'Unknown permit status.', 1;
            END;

            -- A number entered by hand or migrated in the generated format moves its counter past it, so the sequence never issues
            -- that number again (which would fail on the unique index and roll back the draw, every time).
            IF @permitNumber LIKE '[0-9][0-9]-[SG][PO]-[0-9][0-9][0-9][0-9]'
            BEGIN
                DECLARE @bumpKey VARCHAR (20) = CONCAT (SUBSTRING (@permitNumber, 4, 2), '-', LEFT (@permitNumber, 2))
                      , @bumpValue INT        = TRY_CAST (RIGHT (@permitNumber, 4) AS INT);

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

            -- A row-level security block predicate refuses an insert into a county the caller cannot see (error 33504).
            INSERT dbo.permit (permitNumber, commonName, permitTypeCode, licenseId, countyId, permitStatusId, reviewerAppUserId,
                               acreage, npdesNumber, sicCode, effectiveDate, expirationDate, latitude, longitude,
                               ownerFirstName, ownerLastName, ownerSsnCipher, ownerSsnLast4, federalTaxId, wetlandAcres,
                               blastingRequired, reforestationRequired, bondRatePerAcre, submissionKey, applicationReceivedDate)
            VALUES (@permitNumber, @commonName, @permitTypeCode, @licenseId, @countyId, @statusId, @reviewerAppUserId,
                    @acreage, @npdesNumber, @sicCode, @effectiveDate, @expirationDate, @latitude, @longitude,
                    @ownerFirstName, @ownerLastName, @ownerSsnCipher, @ownerSsnLast4, @federalTaxId, @wetlandAcres,
                    @blastingRequired, @reforestationRequired, @bondRatePerAcre, @submissionKey, @applicationReceivedDate);

            SET @permitId = SCOPE_IDENTITY ();

            INSERT dbo.workflowEvent (entityType, entityId, fromStatusCode, toStatusCode, actorAppUserId, comment)
            VALUES ('PERMIT', @permitId, NULL, COALESCE (@initialStatusCode, 'SUB'), @actorId, N'Permit record created.');

            SET @Comments = CONCAT (N'Created permit ', @permitId);
        END
        ELSE
        BEGIN
            DECLARE @identityLocked BIT = CASE WHEN EXISTS (
                SELECT 1 FROM dbo.permit AS p WITH (UPDLOCK, HOLDLOCK)
                  JOIN dbo.permitStatus AS s ON s.permitStatusId = p.permitStatusId
                 WHERE p.permitId = @permitId AND p.isDeleted = 0
                   AND (p.sourcePermitId IS NOT NULL OR s.statusCode IN ('ISS', 'EXPIRED', 'TERMINATED', 'REPLACED'))) THEN 1 ELSE 0 END;

            UPDATE dbo.permit
               SET commonName            = @commonName
                 , permitTypeCode        = CASE WHEN @identityLocked = 1 THEN permitTypeCode ELSE @permitTypeCode END
                 , licenseId             = CASE WHEN @identityLocked = 1 THEN licenseId ELSE @licenseId END
                 , countyId              = CASE WHEN @identityLocked = 1 THEN countyId ELSE @countyId END
                 , reviewerAppUserId     = @reviewerAppUserId
                 , acreage               = @acreage
                 , npdesNumber           = @npdesNumber
                 , sicCode               = @sicCode
                 , applicationReceivedDate = CASE WHEN @updateApplicationReceivedDate = 1 THEN @applicationReceivedDate ELSE applicationReceivedDate END
                 , effectiveDate         = @effectiveDate
                 , expirationDate        = @expirationDate
                 , latitude              = @latitude
                 , longitude             = @longitude
                 , ownerFirstName        = @ownerFirstName
                 , ownerLastName         = @ownerLastName
                 , ownerSsnCipher        = CASE WHEN @updateOwnerSsn = 1 THEN @ownerSsnCipher ELSE ownerSsnCipher END
                 , ownerSsnLast4         = CASE WHEN @updateOwnerSsn = 1 THEN @ownerSsnLast4  ELSE ownerSsnLast4  END
                 , federalTaxId          = @federalTaxId
                 , wetlandAcres          = @wetlandAcres
                 , blastingRequired      = @blastingRequired
                 , reforestationRequired = @reforestationRequired
                 , bondRatePerAcre       = @bondRatePerAcre
             WHERE permitId  = @permitId
               AND isDeleted = 0;

            IF @@ROWCOUNT = 0
            BEGIN
                ;THROW 50100, N'Permit not found.', 1;
            END;

            SET @Comments = CONCAT (N'Updated permit ', @permitId);
        END;

        IF @isDuplicate = 0
        BEGIN
            EXEC auth.uspRecordRecentChange @entityType = 'PERMIT', @entityId = @permitId;
        END;

        SELECT @permitId AS permitId;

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
    , @ObjectName  = N'uspSavePermit'
    , @Description = N'Creates a permit application or updates a permit''s general, site and owner information.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspSavePermit TO applicationRole;
END;
GO
