/*
    dbo.workflowEvent

    History of workflow steps taken on permits and licenses: who moved the record, from which step to which, and when.

    Generated to the ponytail-sql-objects conventions: the seven audit columns, soft delete only,
    DF_/PK_/UX_/IX_/FK_/CK_ naming, the AFTER UPDATE audit trigger, and MS_Description on the
    table and every column. Re-runnable: every CREATE is guarded and nothing is dropped.
*/

SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

-- -------------------------------------------------------------------------------------------
-- 1. The table.
-- -------------------------------------------------------------------------------------------
IF OBJECT_ID (N'dbo.workflowEvent', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.workflowEvent
    (
        workflowEventId          INT              IDENTITY (1, 1) NOT NULL,
        entityType               VARCHAR (10)     NOT NULL,
        entityId                 INT              NOT NULL,
        fromStatusCode           VARCHAR (10)     NULL,
        toStatusCode             VARCHAR (10)     NOT NULL,
        actionCode               VARCHAR (10)     NOT NULL CONSTRAINT DF_dbo_workflowEvent_actionCode DEFAULT ('STEP'),
        actorAppUserId           INT              NULL,
        comment                  NVARCHAR (1000)  NULL,
        occurredUtc              DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_workflowEvent_occurredUtc DEFAULT (SYSUTCDATETIME ()),
        isDeleted                BIT              NOT NULL CONSTRAINT DF_dbo_workflowEvent_isDeleted DEFAULT (0),
        deletedBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_workflowEvent_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_workflowEvent_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy                NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_workflowEvent_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc           DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_workflowEvent_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy               NVARCHAR (255)   NOT NULL CONSTRAINT DF_dbo_workflowEvent_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc          DATETIME2 (3)    NOT NULL CONSTRAINT DF_dbo_workflowEvent_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),

        CONSTRAINT PK_dbo_workflowEvent PRIMARY KEY CLUSTERED (workflowEventId)
    );
END;
GO

IF COL_LENGTH (N'dbo.workflowEvent', N'actionCode') IS NULL
    ALTER TABLE dbo.workflowEvent ADD actionCode VARCHAR (10) NOT NULL CONSTRAINT DF_dbo_workflowEvent_actionCode DEFAULT ('STEP');
GO

IF EXISTS (SELECT 1 FROM sys.check_constraints
            WHERE name = N'CK_dbo_workflowEvent_ActionKnown' AND definition NOT LIKE N'%SUPERSEDE%')
    ALTER TABLE dbo.workflowEvent DROP CONSTRAINT CK_dbo_workflowEvent_ActionKnown;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_workflowEvent_ActionKnown')
BEGIN
    ALTER TABLE dbo.workflowEvent ADD CONSTRAINT CK_dbo_workflowEvent_ActionKnown
        CHECK (actionCode IN ('STEP', 'PAUSE', 'RESTART', 'STOP', 'EXPIRE', 'TERMINATE', 'EXTEND', 'SUPERSEDE'));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = N'CK_dbo_workflowEvent_EntityKnown')
BEGIN
    ALTER TABLE dbo.workflowEvent ADD CONSTRAINT CK_dbo_workflowEvent_EntityKnown CHECK (entityType IN ('PERMIT', 'LICENSE'));
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_dbo_workflowEvent_auth_appUser')
BEGIN
    ALTER TABLE dbo.workflowEvent ADD CONSTRAINT FK_dbo_workflowEvent_auth_appUser FOREIGN KEY (actorAppUserId) REFERENCES auth.appUser (appUserId);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_dbo_workflowEvent_EntityType_EntityId_OccurredUtc' AND object_id = OBJECT_ID (N'dbo.workflowEvent'))
BEGIN
    CREATE INDEX IX_dbo_workflowEvent_EntityType_EntityId_OccurredUtc ON dbo.workflowEvent (entityType, entityId, occurredUtc);
END;
GO

-- -------------------------------------------------------------------------------------------
-- The audit trigger (templates/table.sql section 4). A DEFAULT fires on INSERT only, so this
-- trigger owns modifiedBy / modifiedDateUtc on UPDATE and stamps deletedBy / deletedDateUtc on
-- a soft delete. workflowEventId is an IDENTITY column, so it cannot change and the join is sound.
-- -------------------------------------------------------------------------------------------
/***********************************************************************************************************************
ObjectName:   dbo.trg_au_updt_workflowEvent
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Owns the modification and soft-delete audit columns on dbo.workflowEvent. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc when isDeleted transitions 0 -> 1.

========================================================================================================================
Requirements and Key Dependencies:

dbo.workflowEvent and its primary key workflowEventId (IDENTITY, so it cannot be updated).

========================================================================================================================
Notes:

The actor is SESSION_CONTEXT (N'AppUser'), which the web application sets on every connection, falling back to ORIGINAL_LOGIN ().
An undelete leaves deleted* alone so the record of the delete survives. TRIGGER_NESTLEVEL guards against recursion if
RECURSIVE_TRIGGERS is ever switched on. SET NOCOUNT ON stays on so callers see their own row count once.

========================================================================================================================
Example Usage and Performance:

update dbo.workflowEvent set modifiedBy = modifiedBy where workflowEventId = 1;   -- audit columns follow automatically

One extra set-based UPDATE per statement touching four columns.

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER TRIGGER dbo.trg_au_updt_workflowEvent
ON dbo.workflowEvent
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
      FROM dbo.workflowEvent AS t
      JOIN inserted AS i ON i.workflowEventId = t.workflowEventId
      JOIN deleted  AS d ON d.workflowEventId = t.workflowEventId;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Tamper resistance (added by SMOG-SEC-REVIEW). This is the approval history of every permit and
-- license. scripts/permissions.sql grants applicationRole INSERT and UPDATE on SCHEMA::dbo; here the
-- role is denied direct writes, so the history can only grow, through the workflow procedures,
-- which reach the table by ownership chaining (dbo owns both). An object-level DENY outranks the
-- schema GRANT.
-- -------------------------------------------------------------------------------------------
IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    DENY SELECT, INSERT, UPDATE, DELETE ON dbo.workflowEvent TO applicationRole;
END;
GO

IF DATABASE_PRINCIPAL_ID (N'readOnlyRole') IS NOT NULL
BEGIN
    DENY INSERT, UPDATE, DELETE ON dbo.workflowEvent TO readOnlyRole;
END;
GO

-- -------------------------------------------------------------------------------------------
-- Descriptions: the table, every column, and the trigger.
-- -------------------------------------------------------------------------------------------
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'workflowEvent'
    , @Description = N'History of workflow steps taken on permits and licenses: who moved the record, from which step to which, and when.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'workflowEvent'
    , @ColumnName  = N'workflowEventId'
    , @Description = N'Surrogate key (IDENTITY). No business meaning.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'workflowEvent'
    , @ColumnName  = N'entityType'
    , @Description = N'PERMIT or LICENSE.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'workflowEvent'
    , @ColumnName  = N'entityId'
    , @Description = N'permitId or licenseId, according to entityType.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'workflowEvent'
    , @ColumnName  = N'fromStatusCode'
    , @Description = N'Step before the action. NULL when the record was created.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'workflowEvent'
    , @ColumnName  = N'toStatusCode'
    , @Description = N'Step after the action.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'workflowEvent'
    , @ColumnName  = N'actionCode'
    , @Description = N'Application step, pause, restart, withdrawal or denial, or an issued term expiration, termination, extension or replacement.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'workflowEvent'
    , @ColumnName  = N'actorAppUserId'
    , @Description = N'User who took the action. FK to auth.appUser.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'workflowEvent'
    , @ColumnName  = N'comment'
    , @Description = N'Comment entered with the action.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'workflowEvent'
    , @ColumnName  = N'occurredUtc'
    , @Description = N'UTC time of the action.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'workflowEvent'
    , @ColumnName  = N'isDeleted'
    , @Description = N'Soft-delete flag. 1 = deleted, 0 = active. This database performs no hard deletes; all reads must filter isDeleted = 0.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'workflowEvent'
    , @ColumnName  = N'deletedBy'
    , @Description = N'Login or application user that soft-deleted the row. Stamped by trg_au_updt_workflowEvent when isDeleted transitions 0 -> 1. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'workflowEvent'
    , @ColumnName  = N'deletedDateUtc'
    , @Description = N'UTC timestamp of the soft delete. Stamped by trg_au_updt_workflowEvent on an isDeleted 0 -> 1 transition, with the same instant as modifiedDateUtc. Meaningful only when isDeleted = 1.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'workflowEvent'
    , @ColumnName  = N'createdBy'
    , @Description = N'Application user (SESSION_CONTEXT AppUser) or login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'workflowEvent'
    , @ColumnName  = N'createdDateUtc'
    , @Description = N'UTC timestamp of row insert.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'workflowEvent'
    , @ColumnName  = N'modifiedBy'
    , @Description = N'Application user or login that last modified the row. Maintained by trg_au_updt_workflowEvent; caller-overridable when a statement names the column explicitly.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TABLE'
    , @ObjectName  = N'workflowEvent'
    , @ColumnName  = N'modifiedDateUtc'
    , @Description = N'UTC timestamp of last modification. Recomputed by trg_au_updt_workflowEvent on every UPDATE; a caller-supplied value is overwritten.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'TRIGGER'
    , @ObjectName  = N'trg_au_updt_workflowEvent'
    , @Description = N'Owns the modification and soft-delete audit columns on dbo.workflowEvent. Recomputes modifiedDateUtc on every update and stamps deletedBy / deletedDateUtc on an isDeleted 0 -> 1 transition.';
GO
