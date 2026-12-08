SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/*
ObjectName:   auth.uspRecordRecentChange
Author:       SMOG development team
CreateDate:   2026-12-06
Description:  Records the current user's latest successful change within the caller's record transaction.
Modification History:
    2026-12-06  Initial version.
*/
CREATE OR ALTER PROCEDURE auth.uspRecordRecentChange
      @entityType VARCHAR (10)
    , @entityId   INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @actorAppUserId INT = TRY_CONVERT (INT, SESSION_CONTEXT (N'AppUserId'));
    IF @actorAppUserId IS NULL RETURN;

    BEGIN TRY
        DECLARE @changedUtc DATETIME2 (3) = SYSUTCDATETIME ();

        MERGE auth.recentRecordChange WITH (HOLDLOCK) AS target
        USING (VALUES (@actorAppUserId, @entityType, @entityId, @changedUtc)) AS source (actorAppUserId, entityType, entityId, changedUtc)
           ON target.actorAppUserId = source.actorAppUserId
          AND target.entityType = source.entityType AND target.entityId = source.entityId AND target.isDeleted = 0
        WHEN MATCHED AND target.changedUtc < source.changedUtc THEN
            UPDATE SET changedUtc = source.changedUtc
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (actorAppUserId, entityType, entityId, changedUtc)
            VALUES (source.actorAppUserId, source.entityType, source.entityId, source.changedUtc);
    END TRY
    BEGIN CATCH
        -- The public writer rolls back and records errors when the transaction is uncommittable.
        IF XACT_STATE () <> -1
        BEGIN
            DECLARE @errorMessage NVARCHAR (MAX) = ERROR_MESSAGE (),
                    @errorNumber INT = ERROR_NUMBER (), @errorLine INT = ERROR_LINE ();
            EXEC logs.uspRecordExecutionError
                  @ProcedureName = N'[auth].[uspRecordRecentChange]'
                , @ExecutionLogId = NULL
                , @ErrorMessage = @errorMessage
                , @ErrorNumber = @errorNumber
                , @ErrorLine = @errorLine;
        END;
        ;THROW;
    END CATCH;
END;
GO

EXEC util.uspSetObjectDescription
      @SchemaName = N'auth'
    , @ObjectType = N'PROCEDURE'
    , @ObjectName = N'uspRecordRecentChange'
    , @Description = N'Updates the current actor''s recent record history as part of an authorized record write.';
GO
