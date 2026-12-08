/*
    Database roles and application schemas for SMOG.

    Runs after util.uspSetObjectDescription and BEFORE the logging installers and permissions.sql, because
    those scripts grant to applicationRole and readOnlyRole and silently skip a grant to a role that does not
    exist yet (see .claude/skills/ponytail-sql-objects/references/external-dependencies.md).

      applicationRole  the SMOG web application's database user is a member. Holds the schema grants from
                       0050_permissions.sql plus EXECUTE on each procedure, granted in the procedure's own script.
      readOnlyRole     monitoring and reporting readers. Holds SELECT from 0050_permissions.sql.

    Schemas: auth (authentication and authorization) is created here; dbo exists already; logs and util are
    created by the foundation scripts. All are owned by dbo so procedures reach their tables by ownership
    chaining and the application role needs no table permission in auth at all.

    Re-runnable: every CREATE is guarded.
*/
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NULL
BEGIN
    EXEC (N'CREATE ROLE applicationRole AUTHORIZATION dbo');
END;
GO

IF DATABASE_PRINCIPAL_ID (N'readOnlyRole') IS NULL
BEGIN
    EXEC (N'CREATE ROLE readOnlyRole AUTHORIZATION dbo');
END;
GO

IF SCHEMA_ID (N'auth') IS NULL EXEC (N'CREATE SCHEMA auth AUTHORIZATION dbo');
GO

IF SCHEMA_ID (N'logs') IS NULL EXEC (N'CREATE SCHEMA logs AUTHORIZATION dbo');
GO
