/*
    SQL Server Audit for SMOG: direct access to SSN-bearing tables, credentials and audit evidence, and changes to
    permissions, roles and the audit itself.

    Run by deploy.ps1 only when -ServerAuditPath is given, because it needs server-level permission (ALTER ANY SERVER
    AUDIT, which sysadmin and securityadmin hold) and a folder the SQL Server service account can write to:

        set AuditPath=D:\SqlAudit\
        sqlcmd -S <server> -d <db> -I -C -b -v DbName=<db> -i 95_serverAudit\9510_sqlServerAudit.sql

    AuditPath comes from the environment, which sqlcmd reads as a scripting variable, because a -v value cannot hold
    spaces. deploy.ps1 -ServerAuditPath does this for you.

    What it records, and why:

      Server audit specification (whole instance)
        AUDIT_CHANGE_GROUP                 audits created, changed, stopped: someone switching this off is itself recorded
        SERVER_ROLE_MEMBER_CHANGE_GROUP    sysadmin and other server roles granted or removed
        SERVER_PRINCIPAL_CHANGE_GROUP      logins created, changed, dropped, enabled, disabled
        SERVER_PERMISSION_CHANGE_GROUP     server permissions (CONTROL SERVER, ALTER ANY LOGIN, ...)
        BACKUP_RESTORE_GROUP               every backup and restore (a backup is a copy of every record)
        FAILED_LOGIN_GROUP                 failed SQL Server logins
        SUCCESSFUL_LOGIN_GROUP             every login, with client address and program name

      Database audit specification (this database)
        DATABASE_PERMISSION_CHANGE_GROUP, SCHEMA_OBJECT_PERMISSION_CHANGE_GROUP, DATABASE_OBJECT_PERMISSION_CHANGE_GROUP,
        DATABASE_ROLE_MEMBER_CHANGE_GROUP, DATABASE_PRINCIPAL_CHANGE_GROUP, DATABASE_PRINCIPAL_IMPERSONATION_GROUP
                                           grants, denies, role membership, users, EXECUTE AS
        SELECT/INSERT/UPDATE/DELETE on dbo.permit and dbo.license
                                           the tables holding SSN ciphertext and last four digits
        SELECT/INSERT/UPDATE/DELETE on SCHEMA::auth
                                           password hashes, sign-in codes, sessions
        INSERT/UPDATE/DELETE on SCHEMA::logs
                                           any attempt to write audit evidence other than through its procedures
        EXECUTE on dbo.uspGetPermitOwnerSsn and dbo.uspGetLicenseSsn
                                           the database-side record of every full-SSN reveal

    The application's own traffic is filtered out: records for the application login are dropped when the program name
    is the application's ("SMOG Web", which Smog.Web always sets). SQL Server records table access inside stored
    procedures too (tested: one page produced about 30 records, and every reuse of a pooled connection a login record),
    so without the filter the application's traffic would bury what this audit is for. The application records its own
    activity, per end user, in logs.userActivity, logs.piiDisclosure and logs.ExecutionLog.

    What this audit records is everything else: a DBA's ad-hoc query, another login reading the tables, a role or
    permission change, someone editing the evidence, a backup, and the application login used from any other program
    (SSMS, sqlcmd, a script), with every statement. Tested: the application login running SELECT from sqlcmd was
    recorded, login and statement; a sign-in, search, reveal and save through the application produced nothing.
    The program name is chosen by the client, so someone holding the application's password could set it; restrict
    where that login can connect from (firewall, or a logon trigger on client address) so the filter cannot be used
    to hide.

    The audit names the SQL login. Where SQL Server sees only the shared application login, the end user is in
    logs.userActivity.

    AppLogin (default smog_app) names the application login to filter; deploy.ps1 passes its -AppLogin.

    What the records contain: the statement text of direct statements (whatever the person typed) and, for EXECUTE,
    the procedure name and its parameters. No statement the application sends carries a plaintext SSN: the value is
    encrypted in the application before it reaches SQL Server, and the reveal procedures take only a record id.

    ON_FAILURE = CONTINUE: if the audit file cannot be written, SQL Server keeps serving and the failure is in the
    error log. FAIL_OPERATION would stop audited statements instead; that is a decision for the database owners
    (see SECURITY-REVIEW.md, Part 4).

    Re-runnable: each object is created only if missing; the audit's filter and the login group are brought up to date
    on an existing audit; the audit and both specifications are switched on if they are off. To change anything else a
    specification covers, edit it here and drop the specification first (not the audit).
*/

SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

IF DB_NAME () <> N'$(DbName)'
BEGIN
    ;THROW 50000, N'Connected to the wrong database: -d and -v DbName must name the same database.', 1;
END;
GO

USE master;
GO

-- The filter: everything except the application login acting as the application.
DECLARE @predicate NVARCHAR (MAX) = N'(server_principal_name <> N' + QUOTENAME (N'$(AppLogin)', '''') + N' OR application_name <> N''SMOG Web'')';
DECLARE @stored    NVARCHAR (MAX) = N'([server_principal_name]<>N' + QUOTENAME (N'$(AppLogin)', '''') + N' OR [application_name]<>N''SMOG Web'')';
DECLARE @sql NVARCHAR (MAX);

IF NOT EXISTS (SELECT 1 FROM sys.server_audits WHERE name = N'SMOG_$(DbName)_Audit')
BEGIN
    SET @sql = N'CREATE SERVER AUDIT ' + QUOTENAME (N'SMOG_$(DbName)_Audit')
        + N' TO FILE (FILEPATH = N' + QUOTENAME (N'$(AuditPath)', '''') + N', MAXSIZE = 256 MB, MAX_ROLLOVER_FILES = 200, RESERVE_DISK_SPACE = OFF)'
        + N' WITH (QUEUE_DELAY = 1000, ON_FAILURE = CONTINUE) WHERE ' + @predicate + N';';
    EXEC (@sql);
END
ELSE IF NOT EXISTS (SELECT 1 FROM sys.server_audits WHERE name = N'SMOG_$(DbName)_Audit' AND predicate = @stored)
BEGIN
    SET @sql = N'ALTER SERVER AUDIT ' + QUOTENAME (N'SMOG_$(DbName)_Audit') + N' WITH (STATE = OFF); '
             + N'ALTER SERVER AUDIT ' + QUOTENAME (N'SMOG_$(DbName)_Audit') + N' WHERE ' + @predicate + N'; '
             + N'ALTER SERVER AUDIT ' + QUOTENAME (N'SMOG_$(DbName)_Audit') + N' WITH (STATE = ON);';
    EXEC (@sql);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.server_audit_specifications WHERE name = N'SMOG_$(DbName)_ServerSpec')
BEGIN
    DECLARE @sql NVARCHAR (MAX) = N'CREATE SERVER AUDIT SPECIFICATION ' + QUOTENAME (N'SMOG_$(DbName)_ServerSpec')
        + N' FOR SERVER AUDIT ' + QUOTENAME (N'SMOG_$(DbName)_Audit')
        + N' ADD (AUDIT_CHANGE_GROUP), ADD (SERVER_ROLE_MEMBER_CHANGE_GROUP), ADD (SERVER_PRINCIPAL_CHANGE_GROUP),'
        + N' ADD (SERVER_PERMISSION_CHANGE_GROUP), ADD (BACKUP_RESTORE_GROUP), ADD (FAILED_LOGIN_GROUP), ADD (SUCCESSFUL_LOGIN_GROUP)'
        + N' WITH (STATE = ON);';
    EXEC (@sql);
END
ELSE IF NOT EXISTS (SELECT 1
                      FROM sys.server_audit_specifications AS s
                      JOIN sys.server_audit_specification_details AS d ON d.server_specification_id = s.server_specification_id
                     WHERE s.name = N'SMOG_$(DbName)_ServerSpec' AND d.audit_action_name = N'SUCCESSFUL_LOGIN_GROUP')
BEGIN
    DECLARE @spec NVARCHAR (300) = QUOTENAME (N'SMOG_$(DbName)_ServerSpec');
    DECLARE @alter NVARCHAR (MAX) = N'ALTER SERVER AUDIT SPECIFICATION ' + @spec + N' WITH (STATE = OFF); '
        + N'ALTER SERVER AUDIT SPECIFICATION ' + @spec + N' ADD (SUCCESSFUL_LOGIN_GROUP); '
        + N'ALTER SERVER AUDIT SPECIFICATION ' + @spec + N' WITH (STATE = ON);';
    EXEC (@alter);
END;
GO

IF EXISTS (SELECT 1 FROM sys.server_audits WHERE name = N'SMOG_$(DbName)_Audit' AND is_state_enabled = 0)
BEGIN
    DECLARE @sql NVARCHAR (MAX) = N'ALTER SERVER AUDIT ' + QUOTENAME (N'SMOG_$(DbName)_Audit') + N' WITH (STATE = ON);';
    EXEC (@sql);
END;
GO

IF EXISTS (SELECT 1 FROM sys.server_audit_specifications WHERE name = N'SMOG_$(DbName)_ServerSpec' AND is_state_enabled = 0)
BEGIN
    DECLARE @sql NVARCHAR (MAX) = N'ALTER SERVER AUDIT SPECIFICATION ' + QUOTENAME (N'SMOG_$(DbName)_ServerSpec') + N' WITH (STATE = ON);';
    EXEC (@sql);
END;
GO

USE [$(DbName)];
GO

IF NOT EXISTS (SELECT 1 FROM sys.database_audit_specifications WHERE name = N'SMOG_DatabaseSpec')
BEGIN
    DECLARE @sql NVARCHAR (MAX) = N'CREATE DATABASE AUDIT SPECIFICATION SMOG_DatabaseSpec'
        + N' FOR SERVER AUDIT ' + QUOTENAME (N'SMOG_$(DbName)_Audit')
        + N' ADD (DATABASE_PERMISSION_CHANGE_GROUP), ADD (SCHEMA_OBJECT_PERMISSION_CHANGE_GROUP),'
        + N' ADD (DATABASE_OBJECT_PERMISSION_CHANGE_GROUP), ADD (DATABASE_ROLE_MEMBER_CHANGE_GROUP),'
        + N' ADD (DATABASE_PRINCIPAL_CHANGE_GROUP), ADD (DATABASE_PRINCIPAL_IMPERSONATION_GROUP),'
        + N' ADD (SELECT, INSERT, UPDATE, DELETE ON OBJECT::dbo.permit BY public),'
        + N' ADD (SELECT, INSERT, UPDATE, DELETE ON OBJECT::dbo.license BY public),'
        + N' ADD (SELECT, INSERT, UPDATE, DELETE ON SCHEMA::auth BY public),'
        + N' ADD (INSERT, UPDATE, DELETE ON SCHEMA::logs BY public),'
        + N' ADD (EXECUTE ON OBJECT::dbo.uspGetPermitOwnerSsn BY public),'
        + N' ADD (EXECUTE ON OBJECT::dbo.uspGetLicenseSsn BY public)'
        + N' WITH (STATE = ON);';
    EXEC (@sql);
END;
GO

IF EXISTS (SELECT 1 FROM sys.database_audit_specifications WHERE name = N'SMOG_DatabaseSpec' AND is_state_enabled = 0)
BEGIN
    ALTER DATABASE AUDIT SPECIFICATION SMOG_DatabaseSpec WITH (STATE = ON);
END;
GO

-- Report: what is on, and where it writes.
SELECT a.name AS auditName, a.is_state_enabled AS auditOn, a.on_failure_desc AS onFailure, a.predicate, f.log_file_path AS filePath
     , s.name AS serverSpec, s.is_state_enabled AS serverSpecOn
     , d.name AS databaseSpec, d.is_state_enabled AS databaseSpecOn
  FROM sys.server_audits AS a
  LEFT JOIN sys.server_file_audits AS f ON f.audit_guid = a.audit_guid
  LEFT JOIN sys.server_audit_specifications AS s ON s.audit_guid = a.audit_guid
  LEFT JOIN sys.database_audit_specifications AS d ON d.audit_guid = a.audit_guid
 WHERE a.name = N'SMOG_$(DbName)_Audit';
GO
