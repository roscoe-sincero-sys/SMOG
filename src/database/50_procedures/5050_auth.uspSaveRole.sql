SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   auth.uspSaveRole
Author:       SMOG development team
CreateDate:   2026-12-05
========================================================================================================================
Description:

Creates or changes a role: its name, the permissions it holds from the catalog in auth.permission, and its jurisdiction.

========================================================================================================================
Requirements and Key Dependencies:

auth.role, auth.rolePermission, auth.permission, auth.roleCounty, auth.appUser, auth.userSession, dbo.county, auth.udfActorCan

logs.uspStartExecutionLogging, logs.uspRecordExecutionError and logs.ExecutionLog, installed by
00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Needs manageRoles. Permissions arrive as a JSON array of codes from auth.permission (the conventions take JSON payloads
rather than table-valued parameters); an unknown code is refused. The jurisdiction is all counties (@seesAllCounties =
1) or the counties in @countyIdsJson; at least one is required. A change to the permissions or counties ends the
sessions of the role's users. The save is refused if it would leave no active user able to manage roles. The
superseded flag columns on auth.role (canRead ...) are not written.

Fully instrumented (rule 8): a logs.ExecutionLog row is opened before the transaction and closed after the commit, the
row is re-created in the CATCH if a caller's rollback destroyed it, and a bare ;THROW; re-raises the original error
number. The boilerplate is copied from templates/procedure.sql; only the parameters, @KeyParameters, the work between
the ===== banners and @Comments differ.

Errors this procedure raises itself use THROW with a number the application branches on:
50100 = record not found or not visible to the caller (row-level security), 50101 = the record changed since it was
read, 50102 = the caller's role does not permit the action, 50103 = business rule rejected the request.

The acting user is SESSION_CONTEXT (N'AppUserId'), set read-only by the web application on every connection.

========================================================================================================================
Example Usage and Performance:

exec auth.uspSaveRole @roleCode = 'SUPERVISOR', @roleName = N'Supervisor', @seesAllCounties = 1,
     @permissionCodesJson = N'["read","permits","licenses","permits.insert","permits.update","approve"]';

========================================================================================================================
Modification History:

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC-2
Description:	Permissions are a JSON list of codes from auth.permission, stored in auth.rolePermission, instead of
				one parameter per flag.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE auth.uspSaveRole
      @roleId              INT            = NULL
    , @roleCode            VARCHAR (20)
    , @roleName            NVARCHAR (100)
    , @roleDescription     NVARCHAR (400) = NULL
    , @seesAllCounties     BIT            = 0
    , @permissionCodesJson NVARCHAR (MAX) = N'[]'
    , @countyIdsJson       NVARCHAR (MAX) = N'[]'
    , @keepSessionToken    CHAR (32)      = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 instrumentation. Boilerplate: copied verbatim from templates/procedure.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[auth].[uspSaveRole]')
          , @StartTimeUtc   DATETIME2 (3)  = SYSUTCDATETIME ()
          , @EndTimeUtc     DATETIME2 (3)  = NULL
          , @ExecutionId    BIGINT         = NULL
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @Comments       NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'RoleId=', @roleId, N', RoleCode=', @roleCode, N', SeesAllCounties=', @seesAllCounties);

    BEGIN TRY

        EXEC logs.uspStartExecutionLogging
              @ProcedureName          = @ProcName
            , @KeyParameters          = @KeyParameters
            , @StartDateUtc           = @StartTimeUtc
            , @ReCreatedAfterRollback = 0
            , @ExecutionLogId         = @ExecutionId OUTPUT;

        BEGIN TRANSACTION;

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        IF auth.udfActorCan ('manageRoles') = 0
        BEGIN
            ;THROW 50102, N'Your role does not permit managing roles.', 1;
        END;

        SET @roleCode = UPPER (TRIM (@roleCode));
        SET @roleName = NULLIF (TRIM (@roleName), N'');
        SET @roleDescription = NULLIF (TRIM (@roleDescription), N'');

        IF @roleCode IS NULL OR @roleCode = '' OR @roleCode LIKE '%[^A-Z0-9_]%'
        BEGIN
            ;THROW 50103, N'The role code may contain only letters, digits and underscores.', 1;
        END;

        IF @roleName IS NULL
        BEGIN
            ;THROW 50103, N'The role name is required.', 1;
        END;

        IF ISJSON (@countyIdsJson, ARRAY) = 0 OR ISJSON (@permissionCodesJson, ARRAY) = 0
        BEGIN
            ;THROW 50000, N'@countyIdsJson and @permissionCodesJson must be JSON arrays.', 1;
        END;

        -- Permissions: codes from the catalog. An unknown code is refused rather than ignored, so a typo cannot
        -- silently save a role without the permission someone meant to give it.
        DECLARE @wantedPermissions TABLE (permissionId INT PRIMARY KEY);
        INSERT @wantedPermissions (permissionId)
        SELECT DISTINCT pm.permissionId
          FROM OPENJSON (@permissionCodesJson) AS j
          JOIN auth.permission AS pm ON pm.permissionCode = CAST (j.[value] AS VARCHAR (30)) AND pm.isDeleted = 0;

        IF (SELECT COUNT (DISTINCT CAST ([value] AS VARCHAR (30))) FROM OPENJSON (@permissionCodesJson)) <> (SELECT COUNT (*) FROM @wantedPermissions)
        BEGIN
            ;THROW 50103, N'Unknown permission code.', 1;
        END;

        DECLARE @missingModule NVARCHAR (100);
        SELECT TOP (1) @missingModule = m.permissionName
          FROM @wantedPermissions AS w
          JOIN auth.permission AS p ON p.permissionId = w.permissionId AND p.categoryCode = 'RECORD'
          JOIN auth.permission AS m ON m.permissionCode = LEFT (p.permissionCode, GREATEST (CHARINDEX ('.', p.permissionCode) - 1, 0))
                                   AND m.categoryCode = 'SCREEN' AND m.isDeleted = 0
         WHERE NOT EXISTS (SELECT 1 FROM @wantedPermissions WHERE permissionId = m.permissionId)
         ORDER BY m.sortOrder;
        IF @missingModule IS NOT NULL
        BEGIN
            DECLARE @missingModuleMessage NVARCHAR (200) = CONCAT (N'Select Read for ', @missingModule, N' before granting Create, Update, or Delete.');
            ;THROW 50103, @missingModuleMessage, 1;
        END;

        IF EXISTS (SELECT 1 FROM @wantedPermissions AS w JOIN auth.permission AS p ON p.permissionId = w.permissionId
                    WHERE p.permissionCode IN ('permits', 'licenses', 'financials', 'compliance', 'analytics'))
           AND NOT EXISTS (SELECT 1 FROM @wantedPermissions AS w JOIN auth.permission AS p ON p.permissionId = w.permissionId
                            WHERE p.permissionCode = 'read')
        BEGIN
            ;THROW 50103, N'Select Read records before granting access to a record module or Reports.', 1;
        END;

        -- Jurisdiction: all counties, or at least one county.
        DECLARE @wantedCounties TABLE (countyId INT PRIMARY KEY);
        IF @seesAllCounties = 0
        BEGIN
            INSERT @wantedCounties (countyId)
            SELECT DISTINCT c.countyId
              FROM OPENJSON (@countyIdsJson) AS j
              JOIN dbo.county AS c ON c.countyId = TRY_CAST (j.[value] AS INT) AND c.isDeleted = 0;

            IF NOT EXISTS (SELECT 1 FROM @wantedCounties)
            BEGIN
                ;THROW 50103, N'Choose the jurisdiction: all counties, or at least one county.', 1;
            END;
        END;

        IF EXISTS (SELECT 1 FROM auth.role
                    WHERE roleCode = @roleCode AND isDeleted = 0
                      AND (@roleId IS NULL OR roleId <> @roleId))
        BEGIN
            ;THROW 50103, N'That role code is already in use.', 1;
        END;

        DECLARE @accessChanged BIT = 0
              , @sessionsEnded INT = 0;

        IF @roleId IS NULL
        BEGIN
            INSERT auth.role (roleCode, roleName, roleDescription, seesAllCounties)
            VALUES (@roleCode, @roleName, @roleDescription, @seesAllCounties);
            SET @roleId = SCOPE_IDENTITY ();
        END
        ELSE
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM auth.role WITH (UPDLOCK, HOLDLOCK) WHERE roleId = @roleId AND isDeleted = 0)
            BEGIN
                ;THROW 50100, N'Role not found.', 1;
            END;

            IF EXISTS (SELECT 1 FROM auth.role WHERE roleId = @roleId AND seesAllCounties IS DISTINCT FROM @seesAllCounties)
            BEGIN
                SET @accessChanged = 1;
            END;

            UPDATE auth.role
               SET roleCode        = @roleCode
                 , roleName        = @roleName
                 , roleDescription = @roleDescription
                 , seesAllCounties = @seesAllCounties
             WHERE roleId = @roleId
               AND (   roleCode        IS DISTINCT FROM @roleCode
                    OR roleName        IS DISTINCT FROM @roleName
                    OR roleDescription IS DISTINCT FROM @roleDescription
                    OR seesAllCounties IS DISTINCT FROM @seesAllCounties);
        END;

        -- Permissions: soft-delete those no longer wanted, add new ones.
        UPDATE auth.rolePermission
           SET isDeleted = 1
         WHERE roleId = @roleId
           AND isDeleted = 0
           AND permissionId NOT IN (SELECT permissionId FROM @wantedPermissions);
        IF @@ROWCOUNT > 0
        BEGIN
            SET @accessChanged = 1;
        END;

        INSERT auth.rolePermission (roleId, permissionId)
        SELECT @roleId, w.permissionId
          FROM @wantedPermissions AS w
         WHERE NOT EXISTS (SELECT 1 FROM auth.rolePermission AS rp
                            WHERE rp.roleId = @roleId AND rp.permissionId = w.permissionId AND rp.isDeleted = 0);
        IF @@ROWCOUNT > 0
        BEGIN
            SET @accessChanged = 1;
        END;

        -- Counties: the same.
        UPDATE auth.roleCounty
           SET isDeleted = 1
         WHERE roleId = @roleId
           AND isDeleted = 0
           AND countyId NOT IN (SELECT countyId FROM @wantedCounties);
        IF @@ROWCOUNT > 0
        BEGIN
            SET @accessChanged = 1;
        END;

        INSERT auth.roleCounty (roleId, countyId)
        SELECT @roleId, w.countyId
          FROM @wantedCounties AS w
         WHERE NOT EXISTS (SELECT 1 FROM auth.roleCounty AS rc
                            WHERE rc.roleId = @roleId AND rc.countyId = w.countyId AND rc.isDeleted = 0);
        IF @@ROWCOUNT > 0
        BEGIN
            SET @accessChanged = 1;
        END;

        -- Someone must always be able to manage roles, or the configuration could not be repaired from the application.
        IF NOT EXISTS (SELECT 1
                         FROM auth.appUser        AS u
                         JOIN auth.role           AS r  ON r.roleId = u.roleId AND r.isDeleted = 0
                         JOIN auth.rolePermission AS rp ON rp.roleId = r.roleId AND rp.isDeleted = 0
                         JOIN auth.permission     AS pm ON pm.permissionId = rp.permissionId AND pm.isDeleted = 0
                        WHERE u.isDeleted = 0 AND u.isActive = 1 AND pm.permissionCode = 'manageRoles')
        BEGIN
            ;THROW 50103, N'At least one active user must keep a role that can manage roles.', 1;
        END;

        -- A change to what the role may do ends the sessions of its users, so it applies at once (as for a user's own
        -- role change). @keepSessionToken spares the administrator's own session.
        IF @accessChanged = 1
        BEGIN
            UPDATE s
               SET s.endedUtc      = SYSUTCDATETIME ()
                 , s.endReasonCode = 'PRIVILEGE_CHANGE'
              FROM auth.userSession AS s
              JOIN auth.appUser     AS u ON u.appUserId = s.appUserId
             WHERE u.roleId    = @roleId
               AND u.isDeleted = 0
               AND s.endedUtc  IS NULL
               AND s.isDeleted = 0
               AND s.sessionToken IS DISTINCT FROM @keepSessionToken;
            SET @sessionsEnded = @@ROWCOUNT;
        END;

        DECLARE @userCount INT = (SELECT COUNT (*) FROM auth.appUser WHERE roleId = @roleId AND isDeleted = 0);

        SET @Comments = CONCAT (N'Saved role ', @roleId, N' with ', (SELECT COUNT (*) FROM @wantedPermissions), N' permission(s) and ',
                                (SELECT COUNT (*) FROM @wantedCounties), N' county(ies); access changed = ', @accessChanged, N'; ',
                                @userCount, N' user(s) hold it; ', @sessionsEnded, N' session(s) ended.');

        SELECT @roleId AS roleId, @userCount AS userCount, @sessionsEnded AS sessionsEnded;

        -- =========================================================================================
        -- ===== End of the procedure's own work. ===================================================
        -- =========================================================================================

        IF @@TRANCOUNT > 0
        BEGIN
            COMMIT TRANSACTION;
        END;

        SET @EndTimeUtc = SYSUTCDATETIME ();

        IF @ExecutionId IS NOT NULL
        BEGIN
            UPDATE logs.ExecutionLog
               SET EndDateUtc           = @EndTimeUtc
                 , ElapsedMilliseconds  = CAST (LEAST (DATEDIFF_BIG (MILLISECOND, @StartTimeUtc, @EndTimeUtc)
                                                     , CAST (2147483647 AS BIGINT)) AS INT)
                 , Successful           = 1
                 , Comments             = @Comments
                 , modifiedBy      = ORIGINAL_LOGIN ()
                 , modifiedDateUtc = @EndTimeUtc
             WHERE ExecutionLogId = @ExecutionId;
        END;

    END TRY
    BEGIN CATCH

        SELECT @ErrorNumber = ERROR_NUMBER ()
             , @ErrorProc   = ERROR_PROCEDURE ()
             , @ErrorLine   = ERROR_LINE ()
             , @ErrorMsg    = ERROR_MESSAGE ()
                            + N' (error '  + CAST (ERROR_NUMBER () AS NVARCHAR (11))
                            + N', line '   + CAST (ERROR_LINE ()   AS NVARCHAR (11)) + N')';

        IF XACT_STATE () <> 0
        BEGIN
            ROLLBACK TRANSACTION;
        END;

        BEGIN TRY
            IF @ExecutionId IS NULL
               OR NOT EXISTS (SELECT 1
                                FROM logs.ExecutionLog
                               WHERE ExecutionLogId = @ExecutionId)
            BEGIN
                EXEC logs.uspStartExecutionLogging
                      @ProcedureName          = @ProcName
                    , @KeyParameters          = @KeyParameters
                    , @StartDateUtc           = @StartTimeUtc
                    , @ReCreatedAfterRollback = 1
                    , @ExecutionLogId         = @ExecutionId OUTPUT;
            END;
        END TRY
        BEGIN CATCH
            SET @ExecutionId = NULL;
        END CATCH;

        EXEC logs.uspRecordExecutionError
              @ProcedureName   = @ProcName
            , @KeyParameters   = @KeyParameters
            , @ExecutionLogId  = @ExecutionId
            , @ErrorMessage    = @ErrorMsg
            , @ErrorProcedure  = @ErrorProc
            , @ErrorNumber     = @ErrorNumber
            , @ErrorLine       = @ErrorLine
            , @DynamicSql      = @DynamicSql
            , @ContextMessage  = @ContextMessage;

        ;THROW;

    END CATCH;

    RETURN 0;
END;
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'PROCEDURE'
    , @ObjectName  = N'uspSaveRole'
    , @Description = N'Creates or changes a role: its name, the permissions it holds from the catalog in auth.permission, and its jurisdiction.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON auth.uspSaveRole TO applicationRole;
END;
GO
