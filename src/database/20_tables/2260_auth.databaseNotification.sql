/*
    One receipt and read status for each database change delivered to an authenticated application user.
    Receipts remain available in that user's notification history after the baseline is updated.
*/
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

IF OBJECT_ID (N'auth.databaseNotification', N'U') IS NULL
BEGIN
    CREATE TABLE auth.databaseNotification
    (
        databaseNotificationId BIGINT IDENTITY (1, 1) NOT NULL,
        appUserId              INT    NOT NULL,
        databaseSignatureId   BIGINT NOT NULL,
        readDateUtc           DATETIME2 (3) NULL,

        isDeleted       BIT           NOT NULL CONSTRAINT DF_auth_databaseNotification_isDeleted DEFAULT (0),
        deletedBy       NVARCHAR (255) NOT NULL CONSTRAINT DF_auth_databaseNotification_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc  DATETIME2 (3) NOT NULL CONSTRAINT DF_auth_databaseNotification_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy       NVARCHAR (255) NOT NULL CONSTRAINT DF_auth_databaseNotification_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc  DATETIME2 (3) NOT NULL CONSTRAINT DF_auth_databaseNotification_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy      NVARCHAR (255) NOT NULL CONSTRAINT DF_auth_databaseNotification_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc DATETIME2 (3) NOT NULL CONSTRAINT DF_auth_databaseNotification_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),

        CONSTRAINT PK_auth_databaseNotification PRIMARY KEY CLUSTERED (databaseNotificationId),
        CONSTRAINT UX_auth_databaseNotification_UserSignature UNIQUE (appUserId, databaseSignatureId),
        CONSTRAINT FK_auth_databaseNotification_auth_appUser FOREIGN KEY (appUserId) REFERENCES auth.appUser (appUserId),
        CONSTRAINT FK_auth_databaseNotification_util_databaseSignature FOREIGN KEY (databaseSignatureId) REFERENCES util.databaseSignature (databaseSignatureId)
    );
END;
GO

IF COL_LENGTH (N'auth.databaseNotification', N'readDateUtc') IS NULL
    ALTER TABLE auth.databaseNotification ADD readDateUtc DATETIME2 (3) NULL;
GO

EXEC util.uspSetObjectDescription
      @SchemaName = N'auth'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseNotification'
    , @Description = N'Per-user delivery history for database change notifications.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'auth'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseNotification'
    , @ColumnName = N'databaseNotificationId'
    , @Description = N'Sequential identifier for one notification delivery.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'auth'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseNotification'
    , @ColumnName = N'appUserId'
    , @Description = N'The signed-in application user who received the notification.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'auth'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseNotification'
    , @ColumnName = N'databaseSignatureId'
    , @Description = N'The database change that was delivered.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'auth'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseNotification'
    , @ColumnName = N'readDateUtc'
    , @Description = N'UTC time the recipient read the notification. NULL indicates it is unread.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'auth'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseNotification'
    , @ColumnName = N'isDeleted'
    , @Description = N'Soft-delete flag. Application callers have no direct table access.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'auth'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseNotification'
    , @ColumnName = N'deletedBy'
    , @Description = N'Identity that soft-deleted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'auth'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseNotification'
    , @ColumnName = N'deletedDateUtc'
    , @Description = N'UTC time of the soft delete.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'auth'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseNotification'
    , @ColumnName = N'createdBy'
    , @Description = N'Application user or SQL login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'auth'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseNotification'
    , @ColumnName = N'createdDateUtc'
    , @Description = N'UTC time the notification was delivered to this user.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'auth'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseNotification'
    , @ColumnName = N'modifiedBy'
    , @Description = N'Application user or SQL login responsible for the current row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'auth'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseNotification'
    , @ColumnName = N'modifiedDateUtc'
    , @Description = N'UTC time the current row was recorded.';
GO
