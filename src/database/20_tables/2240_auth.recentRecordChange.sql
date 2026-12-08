/*
    The last time each application user created, edited, or advanced a permit or license.
    Successful changes update the user's own row within the record transaction. Earlier work
    is imported once from existing workflow history and successful audit events.
*/
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

IF OBJECT_ID (N'auth.recentRecordChange', N'U') IS NULL
BEGIN
    BEGIN TRANSACTION;

    CREATE TABLE auth.recentRecordChange
    (
        recentRecordChangeId     BIGINT           IDENTITY (1, 1) NOT NULL,
        actorAppUserId           INT              NOT NULL,
        entityType               VARCHAR (10)     NOT NULL,
        entityId                 INT              NOT NULL,
        changedUtc               DATETIME2 (3)    NOT NULL,
        isDeleted                BIT              NOT NULL CONSTRAINT DF_auth_recentRecordChange_isDeleted DEFAULT (0),
        deletedBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_recentRecordChange_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_recentRecordChange_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_recentRecordChange_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_recentRecordChange_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy               NVARCHAR (255)   NOT NULL CONSTRAINT DF_auth_recentRecordChange_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc          DATETIME2 (3)    NOT NULL CONSTRAINT DF_auth_recentRecordChange_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),

        CONSTRAINT PK_auth_recentRecordChange PRIMARY KEY CLUSTERED (recentRecordChangeId),
        CONSTRAINT CK_auth_recentRecordChange_EntityKnown CHECK (entityType IN ('PERMIT', 'LICENSE')),
        CONSTRAINT FK_auth_recentRecordChange_auth_appUser FOREIGN KEY (actorAppUserId) REFERENCES auth.appUser (appUserId)
    );

    WITH PreviousChanges AS
    (
        SELECT a.appUserId AS actorAppUserId, CONVERT (VARCHAR (10), a.entityType) AS entityType
             , TRY_CONVERT (INT, a.entityKey) AS entityId, a.occurredUtc
          FROM logs.userActivity AS a
         WHERE a.isDeleted = 0
           AND a.outcome = 'SUCCESS'
           AND a.eventType IN ('CREATE', 'UPDATE', 'STATUS_CHANGE')
           AND a.entityType IN ('PERMIT', 'LICENSE')
        UNION ALL
        SELECT w.actorAppUserId, w.entityType, w.entityId, w.occurredUtc
          FROM dbo.workflowEvent AS w
         WHERE w.isDeleted = 0
    )
    INSERT auth.recentRecordChange (actorAppUserId, entityType, entityId, changedUtc)
    SELECT h.actorAppUserId, h.entityType, h.entityId, MAX (h.occurredUtc)
      FROM PreviousChanges AS h
      JOIN auth.appUser AS u ON u.appUserId = h.actorAppUserId
     WHERE h.entityId > 0
     GROUP BY h.actorAppUserId, h.entityType, h.entityId;

    COMMIT TRANSACTION;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_auth_recentRecordChange_ActorEntity'
               AND object_id = OBJECT_ID (N'auth.recentRecordChange'))
BEGIN
    CREATE UNIQUE INDEX UX_auth_recentRecordChange_ActorEntity
        ON auth.recentRecordChange (actorAppUserId, entityType, entityId) WHERE isDeleted = 0;
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_auth_recentRecordChange_ActorEntityChangedUtc'
               AND object_id = OBJECT_ID (N'auth.recentRecordChange'))
BEGIN
    CREATE INDEX IX_auth_recentRecordChange_ActorEntityChangedUtc
        ON auth.recentRecordChange (actorAppUserId, entityType, changedUtc DESC, entityId DESC) WHERE isDeleted = 0;
END;
GO

/*
ObjectName:   auth.trg_au_updt_recentRecordChange
Author:       SMOG development team
CreateDate:   2026-12-06
Description:  Stamps the audit columns when a recent record change is updated.
Modification History:
    2026-12-06  Initial version.
*/
CREATE OR ALTER TRIGGER auth.trg_au_updt_recentRecordChange
ON auth.recentRecordChange
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM inserted) RETURN;

    IF TRIGGER_NESTLEVEL (@@PROCID, 'AFTER', 'DML') > 1 RETURN;

    DECLARE @Now   DATETIME2 (3)  = SYSUTCDATETIME (),
            @Actor NVARCHAR (255) = COALESCE (NULLIF (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), N''), ORIGINAL_LOGIN ());

    UPDATE t
       SET t.modifiedDateUtc = @Now,
           t.modifiedBy      = CASE WHEN UPDATE (modifiedBy)
                                    THEN COALESCE (NULLIF (i.modifiedBy, N''), @Actor)
                                    ELSE @Actor
                               END,
           t.deletedBy       = CASE WHEN d.isDeleted = 0 AND i.isDeleted = 1 THEN @Actor ELSE t.deletedBy      END,
           t.deletedDateUtc  = CASE WHEN d.isDeleted = 0 AND i.isDeleted = 1 THEN @Now   ELSE t.deletedDateUtc END
      FROM auth.recentRecordChange AS t
      JOIN inserted AS i ON i.recentRecordChangeId = t.recentRecordChangeId
      JOIN deleted  AS d ON d.recentRecordChangeId = t.recentRecordChangeId;
END;
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recentRecordChange'
    , @Description = N'The most recent committed change to each permit or license by each application user.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recentRecordChange'
    , @ColumnName  = N'recentRecordChangeId'
    , @Description = N'Surrogate key (IDENTITY). No business meaning.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recentRecordChange'
    , @ColumnName  = N'actorAppUserId'
    , @Description = N'The application user who changed the record. FK to auth.appUser.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recentRecordChange'
    , @ColumnName  = N'entityType'
    , @Description = N'PERMIT or LICENSE.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recentRecordChange'
    , @ColumnName  = N'entityId'
    , @Description = N'The ID of the permit or license.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recentRecordChange'
    , @ColumnName  = N'changedUtc'
    , @Description = N'UTC time of the most recent successful change by this user.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recentRecordChange'
    , @ColumnName  = N'isDeleted'
    , @Description = N'Soft-delete flag. 1 = deleted, 0 = active. This database performs no hard deletes; all reads must filter isDeleted = 0.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recentRecordChange'
    , @ColumnName  = N'deletedBy'
    , @Description = N'Login or application user that soft-deleted the row. Stamped by trg_au_updt_recentRecordChange when isDeleted transitions 0 -> 1. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recentRecordChange'
    , @ColumnName  = N'deletedDateUtc'
    , @Description = N'UTC timestamp of the soft delete. Stamped by trg_au_updt_recentRecordChange on an isDeleted 0 -> 1 transition, with the same instant as modifiedDateUtc. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recentRecordChange'
    , @ColumnName  = N'createdBy'
    , @Description = N'Application user (SESSION_CONTEXT AppUser) or login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recentRecordChange'
    , @ColumnName  = N'createdDateUtc'
    , @Description = N'UTC timestamp of row insert.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recentRecordChange'
    , @ColumnName  = N'modifiedBy'
    , @Description = N'Application user or login that last modified the row. Maintained by trg_au_updt_recentRecordChange; caller-overridable when a statement names the column explicitly.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'recentRecordChange'
    , @ColumnName  = N'modifiedDateUtc'
    , @Description = N'UTC timestamp of last modification. Recomputed by trg_au_updt_recentRecordChange on every UPDATE; a caller-supplied value is overwritten.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'TRIGGER'
    , @ObjectName  = N'trg_au_updt_recentRecordChange'
    , @Description = N'Owns the modification and soft-delete audit columns on auth.recentRecordChange. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc on an isDeleted 0 -> 1 transition.';
GO
