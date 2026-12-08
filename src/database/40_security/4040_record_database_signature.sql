SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

GRANT INSERT ON util.databaseSignature TO ddl_audit_user;
GO

/*
ObjectName:   record_database_signature
Author:       SMOG development team
CreateDate:   2026-12-06
Description:  Records a new signature and connection metadata for database object changes.
Modification History:
    2026-12-06  Initial version.
*/
CREATE OR ALTER TRIGGER record_database_signature
ON DATABASE
WITH EXECUTE AS 'ddl_audit_user'
FOR DDL_DATABASE_LEVEL_EVENTS
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @event XML = EVENTDATA ();
    DECLARE @eventType VARCHAR (80) = @event.value ('(/EVENT_INSTANCE/EventType)[1]', 'VARCHAR(80)');
    DECLARE @priority VARCHAR (10) = CASE
        WHEN @eventType LIKE 'DROP[_]%' THEN 'CRITICAL'
        WHEN @eventType LIKE 'ALTER[_]%' OR @eventType = 'RENAME' THEN 'WARNING'
        WHEN @eventType LIKE 'CREATE[_]%' THEN 'CAUTION'
    END;

    -- Maintenance events such as UPDATE_STATISTICS do not change the application schema.
    IF @priority IS NULL RETURN;

    INSERT util.databaseSignature (dbSignature, eventType, eventPriority, objectType, schemaName, objectName,
                                   loginName, databaseUser, programName, hostName, sqlSpid, ipAddress)
    VALUES (CONVERT (VARCHAR (50), CRYPT_GEN_RANDOM (10), 2), @eventType, @priority,
            @event.value ('(/EVENT_INSTANCE/ObjectType)[1]', 'NVARCHAR(128)'),
            @event.value ('(/EVENT_INSTANCE/SchemaName)[1]', 'SYSNAME'),
            @event.value ('(/EVENT_INSTANCE/ObjectName)[1]', 'SYSNAME'),
            COALESCE (@event.value ('(/EVENT_INSTANCE/LoginName)[1]', 'SYSNAME'), ORIGINAL_LOGIN ()),
            @event.value ('(/EVENT_INSTANCE/UserName)[1]', 'SYSNAME'),
            APP_NAME (), HOST_NAME (), @@SPID, CONVERT (VARCHAR (48), CONNECTIONPROPERTY ('client_net_address')));
END;
GO

ENABLE TRIGGER record_database_signature ON DATABASE;
GO

IF NOT EXISTS (SELECT 1 FROM util.databaseSignature)
BEGIN
    INSERT util.databaseSignature (dbSignature, eventType, eventPriority, objectType, objectName,
                                   loginName, databaseUser, programName, hostName, sqlSpid, ipAddress)
    VALUES (CONVERT (VARCHAR (50), CRYPT_GEN_RANDOM (10), 2), 'BASELINE', 'CAUTION', N'DATABASE', DB_NAME (),
            ORIGINAL_LOGIN (), USER_NAME (), APP_NAME (), HOST_NAME (), @@SPID, CONVERT (VARCHAR (48), CONNECTIONPROPERTY ('client_net_address')));
END;
GO
