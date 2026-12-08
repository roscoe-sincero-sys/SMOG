SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/*
ObjectName:   util.uspGetDatabaseNotifications
Author:       SMOG development team
CreateDate:   2026-12-06
Description:  Delivers new DDL events, records reads, and returns notification history for the active session's user.
Modification History:
    2026-12-06  Initial version.
*/
CREATE OR ALTER PROCEDURE util.uspGetDatabaseNotifications
      @sessionToken            CHAR (32)
    , @expectedSignature       VARCHAR (50) = NULL
    , @absoluteLifetimeMinutes INT          = 720
    , @pageNumber              INT          = 1
    , @pageSize                INT          = 25
    , @readThroughId           BIGINT       = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        DECLARE @appUserId INT = TRY_CONVERT (INT, SESSION_CONTEXT (N'AppUserId'));
        IF @appUserId IS NULL OR NOT EXISTS (SELECT 1 FROM auth.userSession AS s
                                             JOIN auth.appUser AS u ON u.appUserId = s.appUserId
                                            WHERE s.sessionToken = @sessionToken AND s.appUserId = @appUserId
                                              AND s.isDeleted = 0 AND s.endedUtc IS NULL AND u.isActive = 1 AND u.isDeleted = 0
                                              AND s.startedUtc > DATEADD (MINUTE, -@absoluteLifetimeMinutes, SYSUTCDATETIME ()))
        BEGIN
            ;THROW 50102, N'An active session is required to receive notifications.', 1;
        END;

        SET @pageSize = LEAST (GREATEST (@pageSize, 1), 100);
        DECLARE @currentId BIGINT, @currentSignature VARCHAR (50), @baselineId BIGINT;
        SELECT TOP (1) @currentId = databaseSignatureId, @currentSignature = dbSignature
          FROM util.databaseSignature WHERE isDeleted = 0 ORDER BY databaseSignatureId DESC;
        SELECT @baselineId = databaseSignatureId
          FROM util.databaseSignature WHERE dbSignature = @expectedSignature AND isDeleted = 0;

        IF @baselineId < @currentId
        BEGIN
            -- Delivery happens only on an authenticated request. The unique key and locking also deduplicate tabs.
            INSERT auth.databaseNotification (appUserId, databaseSignatureId)
            SELECT @appUserId, d.databaseSignatureId
              FROM util.databaseSignature AS d
             WHERE d.databaseSignatureId > @baselineId AND d.databaseSignatureId <= @currentId AND d.isDeleted = 0
               AND d.eventType <> 'BASELINE'
               AND EXISTS (SELECT 1 FROM auth.userSession AS s
                            WHERE s.sessionToken = @sessionToken AND s.appUserId = @appUserId
                              AND s.isDeleted = 0 AND s.endedUtc IS NULL)
               AND NOT EXISTS (SELECT 1 FROM auth.databaseNotification AS n WITH (UPDLOCK, HOLDLOCK)
                               WHERE n.appUserId = @appUserId AND n.databaseSignatureId = d.databaseSignatureId);
        END;

        IF @readThroughId IS NOT NULL
           AND EXISTS (SELECT 1 FROM auth.databaseNotification
                        WHERE appUserId = @appUserId AND databaseSignatureId = @readThroughId AND isDeleted = 0)
        BEGIN
            DECLARE @readDateUtc DATETIME2 (3) = SYSUTCDATETIME ();
            UPDATE n
               SET readDateUtc = @readDateUtc,
                   modifiedDateUtc = @readDateUtc,
                   modifiedBy = COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())
              FROM auth.databaseNotification AS n
             WHERE n.appUserId = @appUserId AND n.isDeleted = 0 AND n.readDateUtc IS NULL
               AND n.databaseSignatureId <= @readThroughId
               AND EXISTS (SELECT 1 FROM auth.userSession AS s
                            WHERE s.sessionToken = @sessionToken AND s.appUserId = @appUserId
                              AND s.isDeleted = 0 AND s.endedUtc IS NULL);
        END;

        DECLARE @totalCount INT, @unreadCount INT;
        SELECT @totalCount = COUNT (*),
               @unreadCount = COUNT (CASE WHEN n.readDateUtc IS NULL AND n.databaseSignatureId > @baselineId THEN 1 END)
          FROM auth.databaseNotification AS n
          JOIN util.databaseSignature AS d ON d.databaseSignatureId = n.databaseSignatureId
         WHERE n.appUserId = @appUserId AND n.isDeleted = 0 AND d.isDeleted = 0;
        DECLARE @lastPage INT = GREATEST (1, (@totalCount - 1) / @pageSize + 1);
        SET @pageNumber = LEAST (GREATEST (@pageNumber, 1), @lastPage);

        SELECT CAST (CASE WHEN @expectedSignature <> @currentSignature THEN 1 ELSE 0 END AS BIT) AS hasChanged
             , CAST (CASE WHEN @baselineId IS NOT NULL THEN 1 ELSE 0 END AS BIT) AS hasBaseline
             , CAST (CASE WHEN @unreadCount > 0 THEN 1 ELSE 0 END AS BIT) AS hasUnread
             , @totalCount AS totalCount, @pageNumber AS pageNumber, @pageSize AS pageSize;

        SELECT n.databaseSignatureId, d.eventType, d.eventPriority, d.objectType, d.schemaName, d.objectName
             , d.loginName, d.hostName, d.ipAddress, d.createdDateUtc
          FROM auth.databaseNotification AS n
          JOIN util.databaseSignature AS d ON d.databaseSignatureId = n.databaseSignatureId AND d.isDeleted = 0
         WHERE n.appUserId = @appUserId AND n.isDeleted = 0
         ORDER BY n.databaseSignatureId DESC
        OFFSET (CONVERT (BIGINT, @pageNumber) - 1) * @pageSize ROWS
         FETCH NEXT @pageSize ROWS ONLY;
    END TRY
    BEGIN CATCH
        DECLARE @errorMessage NVARCHAR (MAX) = ERROR_MESSAGE (),
                @errorNumber INT = ERROR_NUMBER (), @errorLine INT = ERROR_LINE ();
        EXEC logs.uspRecordExecutionError
              @ProcedureName = N'[util].[uspGetDatabaseNotifications]'
            , @ExecutionLogId = NULL
            , @ErrorMessage = @errorMessage
            , @ErrorNumber = @errorNumber
            , @ErrorLine = @errorLine;
        ;THROW;
    END CATCH;
END;
GO

EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'PROCEDURE'
    , @ObjectName = N'uspGetDatabaseNotifications'
    , @Description = N'Delivers recorded changes and tracks reads for the requesting signed-in user.';
GO

GRANT EXECUTE ON util.uspGetDatabaseNotifications TO applicationRole;
GO
