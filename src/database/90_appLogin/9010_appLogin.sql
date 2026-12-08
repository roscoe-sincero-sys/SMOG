/*
    Optional: the SQL login and database user the SMOG web application connects as, made a member of applicationRole.

    Run by deploy.ps1 only when -AppLogin is given. sqlcmd variables:
        $(AppLogin)     login and user name, e.g. smog_app
        $(AppPassword)  password for a new login (ignored when the login already exists)

    The application user is deliberately NOT db_owner: row-level security grants db_owner maintenance access when no
    application user is in session context, and the web application must never fall into that branch.

    Production deployments that use Windows or Entra ID authentication create the user FROM EXTERNAL PROVIDER or FOR
    LOGIN [DOMAIN\account] instead and add it to applicationRole the same way.
*/
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

IF SUSER_ID (N'$(AppLogin)') IS NULL
BEGIN
    DECLARE @sql NVARCHAR (MAX) = N'CREATE LOGIN ' + QUOTENAME (N'$(AppLogin)')
                                + N' WITH PASSWORD = ' + QUOTENAME (N'$(AppPassword)', '''')
                                + N', CHECK_POLICY = ON, CHECK_EXPIRATION = OFF';
    EXEC (@sql);
END;
GO

IF DATABASE_PRINCIPAL_ID (N'$(AppLogin)') IS NULL
BEGIN
    DECLARE @sql NVARCHAR (MAX) = N'CREATE USER ' + QUOTENAME (N'$(AppLogin)') + N' FOR LOGIN ' + QUOTENAME (N'$(AppLogin)');
    EXEC (@sql);
END;
GO

IF IS_ROLEMEMBER (N'applicationRole', N'$(AppLogin)') = 0
BEGIN
    DECLARE @sql NVARCHAR (MAX) = N'ALTER ROLE applicationRole ADD MEMBER ' + QUOTENAME (N'$(AppLogin)');
    EXEC (@sql);
END;
GO
