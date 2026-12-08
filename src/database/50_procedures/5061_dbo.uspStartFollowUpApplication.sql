SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/*
ObjectName:   dbo.uspStartFollowUpApplication
Author:       SMOG development team
CreateDate:   2026-12-06
Description:  Starts an independent application for an existing permit or license.
Modification History:
    2026-12-06  Initial version.
*/
CREATE OR ALTER PROCEDURE dbo.uspStartFollowUpApplication
      @entityType              VARCHAR (10)
    , @applicationTypeCode     VARCHAR (12)
    , @sourceId                INT
    , @licenseeId              INT = NULL
    , @destinationLicenseId    INT = NULL
    , @transferConsentConfirmed BIT = 0
    , @receivedDate            DATE
    , @proposedExpirationDate  DATE = NULL
    , @submissionKey           UNIQUEIDENTIFIER = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @procedureName NVARCHAR (300) = N'[dbo].[uspStartFollowUpApplication]',
            @keyParameters NVARCHAR (MAX) = CONCAT (N'EntityType=', @entityType, N', SourceId=', @sourceId, N', ApplicationType=', @applicationTypeCode),
            @startedUtc DATETIME2 (3) = SYSUTCDATETIME (),
            @executionId BIGINT;

    BEGIN TRY
        EXEC logs.uspStartExecutionLogging
              @ProcedureName = @procedureName
            , @KeyParameters = @keyParameters
            , @StartDateUtc = @startedUtc
            , @ReCreatedAfterRollback = 0
            , @ExecutionLogId = @executionId OUTPUT;

        DECLARE @permission VARCHAR (30) = CASE @entityType WHEN 'PERMIT' THEN 'permits.insert' WHEN 'LICENSE' THEN 'licenses.insert' END;
        IF @permission IS NULL OR auth.udfActorCan (@permission) = 0
        BEGIN
            ;THROW 50102, N'Your role does not permit starting this application.', 1;
        END;

        IF @applicationTypeCode IS NULL
           OR @applicationTypeCode NOT IN ('RENEWAL', 'TRANSFER', 'MODIFICATION')
           OR (@entityType = 'LICENSE' AND @applicationTypeCode <> 'RENEWAL')
        BEGIN
            ;THROW 50103, N'Choose an available application type.', 1;
        END;

        DECLARE @today DATE = CAST (SYSDATETIMEOFFSET () AT TIME ZONE 'Eastern Standard Time' AS DATE);
        IF @receivedDate IS NULL OR @receivedDate > @today
        BEGIN
            ;THROW 50103, N'Enter the application received date on or before today.', 1;
        END;
        IF @applicationTypeCode = 'RENEWAL' AND @proposedExpirationDate <= @today
        BEGIN
            ;THROW 50103, N'The proposed expiration date must be in the future.', 1;
        END;

        BEGIN TRANSACTION;
        DECLARE @id INT, @oldStatus VARCHAR (10), @oldNumber VARCHAR (20), @oldEnd DATE, @oldExpiry DATE, @replacedBy INT;

        IF @entityType = 'PERMIT'
        BEGIN
            DECLARE @type CHAR (2), @sourceLicensee INT, @fromSeries INT, @destinationSeries INT;
            SELECT @oldStatus = s.statusCode, @type = p.permitTypeCode, @oldNumber = p.permitNumber,
                   @oldExpiry = p.expirationDate, @oldEnd = COALESCE (p.actualEndDate, p.expirationDate),
                   @replacedBy = p.replacedByPermitId, @sourceLicensee = COALESCE (l.rootLicenseId, l.licenseId)
              FROM dbo.permit AS p WITH (UPDLOCK, HOLDLOCK)
              JOIN dbo.permitStatus AS s ON s.permitStatusId = p.permitStatusId
              LEFT JOIN dbo.license AS l ON l.licenseId = p.licenseId AND l.isDeleted = 0
             WHERE p.permitId = @sourceId AND p.isDeleted = 0;

            IF @oldStatus IS NULL
            BEGIN
                ;THROW 50100, N'Permit not found.', 1;
            END;
            IF @submissionKey IS NOT NULL
                SELECT @id = permitId FROM dbo.permit WITH (UPDLOCK, HOLDLOCK)
                 WHERE submissionKey = @submissionKey AND sourcePermitId = @sourceId AND applicationTypeCode = @applicationTypeCode AND isDeleted = 0;

            IF @id IS NULL
            BEGIN
                IF @type <> 'SP' OR @oldNumber IS NULL OR @replacedBy IS NOT NULL OR @oldStatus NOT IN ('ISS', 'EXPIRED')
                   OR (@applicationTypeCode <> 'RENEWAL' AND (@oldStatus <> 'ISS' OR @oldEnd < @today))
                BEGIN
                    ;THROW 50103, N'The selected surface mining permit is unavailable for this application.', 1;
                END;

                SELECT @fromSeries = COALESCE (rootLicenseId, licenseId) FROM dbo.license
                 WHERE licenseId = @licenseeId AND isDeleted = 0;
                IF @sourceLicensee IS NULL OR @fromSeries IS DISTINCT FROM @sourceLicensee
                BEGIN
                    ;THROW 50103, N'Select the current licensee and a permit held by that licensee.', 1;
                END;

                IF EXISTS (SELECT 1 FROM dbo.permit AS child
                            JOIN dbo.permitStatus AS s ON s.permitStatusId = child.permitStatusId
                           WHERE child.sourcePermitId = @sourceId AND child.isDeleted = 0
                             AND s.statusCode NOT IN ('ISS', 'DENIED', 'WITHDRAWN', 'EXPIRED', 'TERMINATED', 'REPLACED'))
                BEGIN
                    ;THROW 50103, N'An application is already in progress for this permit.', 1;
                END;

                IF @applicationTypeCode = 'TRANSFER'
                BEGIN
                    SELECT @destinationSeries = COALESCE (l.rootLicenseId, l.licenseId)
                      FROM dbo.license AS l JOIN dbo.licenseStatus AS s ON s.licenseStatusId = l.licenseStatusId
                     WHERE l.licenseId = @destinationLicenseId AND l.isDeleted = 0 AND l.replacedByLicenseId IS NULL
                       AND s.statusCode = 'ISS' AND (l.expirationDate IS NULL OR l.expirationDate >= @today);
                    IF @destinationSeries IS NULL OR @destinationSeries = @fromSeries OR ISNULL (@transferConsentConfirmed, 0) = 0
                    BEGIN
                        ;THROW 50103, N'Choose a different active licensee and confirm the current licensee agreed to the transfer.', 1;
                    END;
                END;
                IF @applicationTypeCode = 'RENEWAL' AND @proposedExpirationDate <= @oldExpiry
                BEGIN
                    ;THROW 50103, N'The new expiration date must be after the current expiration date.', 1;
                END;

                INSERT dbo.permit (permitNumber, commonName, permitTypeCode, licenseId, countyId, permitStatusId,
                                   reviewerAppUserId, acreage, npdesNumber, sicCode, latitude, longitude,
                                   ownerFirstName, ownerLastName, ownerSsnCipher, ownerSsnLast4, federalTaxId,
                                   wetlandAcres, blastingRequired, reforestationRequired, bondRatePerAcre,
                                   applicationReceivedDate, expirationDate, actualEndDate, applicationTypeCode,
                                   sourcePermitId, rootPermitId, transferConsentConfirmed, submissionKey)
                SELECT p.permitNumber, p.commonName, p.permitTypeCode,
                       CASE WHEN @applicationTypeCode = 'TRANSFER' THEN @destinationLicenseId ELSE @licenseeId END,
                       p.countyId, s.permitStatusId, p.reviewerAppUserId, p.acreage, p.npdesNumber, p.sicCode, p.latitude, p.longitude,
                       CASE WHEN @applicationTypeCode <> 'TRANSFER' THEN p.ownerFirstName END,
                       CASE WHEN @applicationTypeCode <> 'TRANSFER' THEN p.ownerLastName END,
                       CASE WHEN @applicationTypeCode <> 'TRANSFER' THEN p.ownerSsnCipher END,
                       CASE WHEN @applicationTypeCode <> 'TRANSFER' THEN p.ownerSsnLast4 END,
                       CASE WHEN @applicationTypeCode <> 'TRANSFER' THEN p.federalTaxId END,
                       p.wetlandAcres, p.blastingRequired, p.reforestationRequired, p.bondRatePerAcre, @receivedDate,
                       CASE WHEN @applicationTypeCode = 'RENEWAL' THEN @proposedExpirationDate ELSE p.expirationDate END,
                       CASE WHEN @applicationTypeCode <> 'RENEWAL' THEN p.actualEndDate END,
                       @applicationTypeCode, p.permitId, COALESCE (p.rootPermitId, p.permitId),
                       IIF (@applicationTypeCode = 'TRANSFER', 1, 0), @submissionKey
                  FROM dbo.permit AS p
                 CROSS JOIN dbo.permitStatus AS s
                 WHERE p.permitId = @sourceId AND s.statusCode = 'SUB' AND s.isDeleted = 0;
                SET @id = CONVERT (INT, SCOPE_IDENTITY ());
            END;
        END
        ELSE
        BEGIN
            SELECT @oldStatus = s.statusCode, @oldNumber = l.licenseNumber, @oldExpiry = l.expirationDate, @replacedBy = l.replacedByLicenseId
              FROM dbo.license AS l WITH (UPDLOCK, HOLDLOCK)
              JOIN dbo.licenseStatus AS s ON s.licenseStatusId = l.licenseStatusId
             WHERE l.licenseId = @sourceId AND l.isDeleted = 0;

            IF @oldStatus IS NULL
            BEGIN
                ;THROW 50100, N'License not found.', 1;
            END;
            IF @submissionKey IS NOT NULL
                SELECT @id = licenseId FROM dbo.license WITH (UPDLOCK, HOLDLOCK)
                 WHERE submissionKey = @submissionKey AND sourceLicenseId = @sourceId AND isDeleted = 0;

            IF @id IS NULL
            BEGIN
                IF @oldNumber IS NULL OR @replacedBy IS NOT NULL OR @oldStatus NOT IN ('ISS', 'EXPIRED')
                BEGIN
                    ;THROW 50103, N'The selected license is unavailable for renewal.', 1;
                END;
                IF @proposedExpirationDate <= @oldExpiry
                BEGIN
                    ;THROW 50103, N'The new expiration date must be after the current expiration date.', 1;
                END;
                IF EXISTS (SELECT 1 FROM dbo.license AS child
                            JOIN dbo.licenseStatus AS s ON s.licenseStatusId = child.licenseStatusId
                           WHERE child.sourceLicenseId = @sourceId AND child.isDeleted = 0
                             AND s.statusCode NOT IN ('ISS', 'DENIED', 'WITHDRAWN', 'EXPIRED'))
                BEGIN
                    ;THROW 50103, N'A renewal is already in progress for this license.', 1;
                END;

                DECLARE @controlNumber INT;
                IF NOT EXISTS (SELECT 1 FROM dbo.identifierSequence WITH (UPDLOCK, HOLDLOCK) WHERE sequenceKey = 'CONTROL' AND isDeleted = 0)
                    INSERT dbo.identifierSequence (sequenceKey, lastValue) VALUES ('CONTROL', (SELECT COALESCE (MAX (controlNumber), 19000) FROM dbo.license));
                UPDATE dbo.identifierSequence SET @controlNumber = lastValue = lastValue + 1 WHERE sequenceKey = 'CONTROL' AND isDeleted = 0;

                INSERT dbo.license (licenseNumber, companyName, controlNumber, licenseeSsnCipher, licenseeSsnLast4,
                                    federalTaxId, licenseStatusId, applicationDate, lastActionDate, expirationDate,
                                    applicationTypeCode, sourceLicenseId, rootLicenseId, submissionKey)
                SELECT l.licenseNumber, l.companyName, @controlNumber, l.licenseeSsnCipher, l.licenseeSsnLast4,
                       l.federalTaxId, s.licenseStatusId, @receivedDate, @today, @proposedExpirationDate,
                       'RENEWAL', l.licenseId, COALESCE (l.rootLicenseId, l.licenseId), @submissionKey
                  FROM dbo.license AS l CROSS JOIN dbo.licenseStatus AS s
                 WHERE l.licenseId = @sourceId AND s.statusCode = 'SUB' AND s.isDeleted = 0;
                SET @id = CONVERT (INT, SCOPE_IDENTITY ());
            END;
        END;

        IF @id IS NULL
        BEGIN
            ;THROW 50103, N'The submission workflow step is unavailable.', 1;
        END;
        IF NOT EXISTS (SELECT 1 FROM dbo.workflowEvent WHERE entityType = @entityType AND entityId = @id AND isDeleted = 0)
        BEGIN
            INSERT dbo.workflowEvent (entityType, entityId, fromStatusCode, toStatusCode, actorAppUserId, comment)
            VALUES (@entityType, @id, NULL, 'SUB', TRY_CONVERT (INT, SESSION_CONTEXT (N'AppUserId')),
                    CASE @applicationTypeCode WHEN 'TRANSFER' THEN N'Transfer application received with current licensee consent.'
                         WHEN 'MODIFICATION' THEN N'Modification application received.' ELSE N'Renewal application received.' END);
            EXEC auth.uspRecordRecentChange @entityType = @entityType, @entityId = @id;
        END;

        COMMIT TRANSACTION;
        UPDATE logs.ExecutionLog
           SET EndDateUtc = SYSUTCDATETIME (), ElapsedMilliseconds = DATEDIFF (MILLISECOND, @startedUtc, SYSUTCDATETIME ()),
               Successful = 1, modifiedBy = ORIGINAL_LOGIN (), modifiedDateUtc = SYSUTCDATETIME ()
         WHERE ExecutionLogId = @executionId;
        SELECT @id AS applicationId;
    END TRY
    BEGIN CATCH
        DECLARE @errorNumber INT = ERROR_NUMBER (), @errorLine INT = ERROR_LINE (), @errorMessage NVARCHAR (MAX) = ERROR_MESSAGE ();
        IF XACT_STATE () <> 0 ROLLBACK TRANSACTION;
        EXEC logs.uspRecordExecutionError
              @ProcedureName = @procedureName, @KeyParameters = @keyParameters, @ExecutionLogId = @executionId,
              @ErrorMessage = @errorMessage, @ErrorNumber = @errorNumber, @ErrorLine = @errorLine;
        ;THROW;
    END CATCH;
END;
GO

EXEC util.uspSetObjectDescription
      @SchemaName = N'dbo'
    , @ObjectType = N'PROCEDURE'
    , @ObjectName = N'uspStartFollowUpApplication'
    , @Description = N'Creates an authorized follow-up application that shares the identifier of its predecessor.';
GO

GRANT EXECUTE ON dbo.uspStartFollowUpApplication TO applicationRole;
GO
