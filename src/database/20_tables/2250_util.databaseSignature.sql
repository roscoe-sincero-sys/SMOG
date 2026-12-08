/*
    Append-only database signatures recorded by the DDL trigger. Temporal versioning retains history
    if a database administrator changes a current row. The application reads through procedures.
*/
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

IF OBJECT_ID (N'util.databaseSignature', N'U') IS NULL
BEGIN
    CREATE TABLE util.databaseSignature
    (
        databaseSignatureId BIGINT       IDENTITY (1, 1) NOT NULL,
        dbSignature         VARCHAR (50) NOT NULL,
        eventType           VARCHAR (80) NOT NULL,
        eventPriority       VARCHAR (10) NOT NULL,
        objectType          NVARCHAR (128) NULL,
        schemaName          SYSNAME      NULL,
        objectName          SYSNAME      NULL,
        loginName           SYSNAME      NULL,
        databaseUser        SYSNAME      NULL,
        programName         NVARCHAR (128) NULL,
        hostName            NVARCHAR (128) NULL,
        sqlSpid             INT          NULL,
        ipAddress           VARCHAR (48) NULL,

        isDeleted       BIT           NOT NULL CONSTRAINT DF_util_databaseSignature_isDeleted DEFAULT (0),
        deletedBy       NVARCHAR (255) NOT NULL CONSTRAINT DF_util_databaseSignature_deletedBy DEFAULT (ORIGINAL_LOGIN ()),
        deletedDateUtc  DATETIME2 (3) NOT NULL CONSTRAINT DF_util_databaseSignature_deletedDateUtc DEFAULT (SYSUTCDATETIME ()),
        createdBy       NVARCHAR (255) NOT NULL CONSTRAINT DF_util_databaseSignature_createdBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        createdDateUtc  DATETIME2 (3) NOT NULL CONSTRAINT DF_util_databaseSignature_createdDateUtc DEFAULT (SYSUTCDATETIME ()),
        modifiedBy      NVARCHAR (255) NOT NULL CONSTRAINT DF_util_databaseSignature_modifiedBy DEFAULT (COALESCE (CAST (SESSION_CONTEXT (N'AppUser') AS NVARCHAR (255)), ORIGINAL_LOGIN ())),
        modifiedDateUtc DATETIME2 (3) NOT NULL CONSTRAINT DF_util_databaseSignature_modifiedDateUtc DEFAULT (SYSUTCDATETIME ()),
        validFrom DATETIME2 (7) GENERATED ALWAYS AS ROW START HIDDEN NOT NULL
            CONSTRAINT DF_util_databaseSignature_validFrom DEFAULT (SYSUTCDATETIME ()),
        validTo DATETIME2 (7) GENERATED ALWAYS AS ROW END HIDDEN NOT NULL
            CONSTRAINT DF_util_databaseSignature_validTo DEFAULT (CONVERT (DATETIME2 (7), '9999-12-31T23:59:59.9999999')),
        PERIOD FOR SYSTEM_TIME (validFrom, validTo),
        CONSTRAINT PK_util_databaseSignature PRIMARY KEY CLUSTERED (databaseSignatureId),
        CONSTRAINT UX_util_databaseSignature_dbSignature UNIQUE (dbSignature),
        CONSTRAINT CK_util_databaseSignature_Priority CHECK (eventPriority IN ('CRITICAL', 'WARNING', 'CAUTION'))
    )
    WITH (SYSTEM_VERSIONING = ON (HISTORY_TABLE = history.databaseSignature, DATA_CONSISTENCY_CHECK = ON));
END;
GO

EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @Description = N'Append-only signatures for database DDL events, with temporal row history.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'databaseSignatureId'
    , @Description = N'Sequential identifier for a recorded database change.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'dbSignature'
    , @Description = N'Random hexadecimal signature used as the application configuration baseline.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'eventType'
    , @Description = N'SQL Server DDL event, or BASELINE at initialization.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'eventPriority'
    , @Description = N'CRITICAL for drops, WARNING for alterations and CAUTION for creation.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'objectType'
    , @Description = N'Object type reported in the DDL event.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'schemaName'
    , @Description = N'Schema name reported in the DDL event.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'objectName'
    , @Description = N'Object name reported in the DDL event.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'loginName'
    , @Description = N'SQL login that executed the DDL.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'databaseUser'
    , @Description = N'Database user reported in the DDL event.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'programName'
    , @Description = N'Client application name from the SQL connection.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'hostName'
    , @Description = N'Client-supplied SQL connection host name.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'sqlSpid'
    , @Description = N'SQL Server session ID for the DDL statement.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'ipAddress'
    , @Description = N'Client IP observed by SQL Server, when available.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'isDeleted'
    , @Description = N'Soft-delete flag. Application callers have no direct table access.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'deletedBy'
    , @Description = N'Identity that soft-deleted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'deletedDateUtc'
    , @Description = N'UTC time of the soft delete.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'createdBy'
    , @Description = N'Application user or SQL login that inserted the row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'createdDateUtc'
    , @Description = N'UTC time the row was inserted.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'modifiedBy'
    , @Description = N'Application user or SQL login responsible for the current row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'modifiedDateUtc'
    , @Description = N'UTC time the current row was recorded.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'validFrom'
    , @Description = N'UTC start of this system-versioned row.';
GO
EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'TABLE'
    , @ObjectName = N'databaseSignature'
    , @ColumnName = N'validTo'
    , @Description = N'UTC end of this system-versioned row.';
GO
