SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   auth.uspSaveUser
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Creates or updates a user: profile, role and active flag. Jurisdiction comes from the role.

========================================================================================================================
Requirements and Key Dependencies:

auth.appUser, auth.role, auth.userSession, auth.udfActorCan, auth.udfRoleIsWithin

logs.uspStartExecutionLogging, logs.uspRecordExecutionError and logs.ExecutionLog, installed by
00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

A change of role or active flag ends the user's active sessions. Without manageRoles, the caller may assign only roles
within their own and change only users whose role is within their own (auth.udfRoleIsWithin).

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

exec auth.uspSaveUser @userName = N'jdoe', @displayName = N'Jane Doe', @email = N'jdoe@example.org', @roleCode = 'REVIEWER';

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-SEC-REVIEW
Description:	Ends the user's sessions (auth.userSession) when their role, active flag or counties change; added @keepSessionToken
and the sessionsEnded result column.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC
Description:	Counties are no longer assigned per user (they belong to the role). Without manageRoles, a user administrator
				may assign only roles within their own and change only users whose role is within their own.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC-2
Description:	The self-check reads the manageUsers permission from auth.rolePermission.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE auth.uspSaveUser
      @appUserId      INT            = NULL
    , @userName       NVARCHAR (100)
    , @displayName    NVARCHAR (200)
    , @email          NVARCHAR (256)
    , @jobTitle       NVARCHAR (100) = NULL
    , @roleCode       VARCHAR (20)
    , @isActive       BIT            = 1
    , @keepSessionToken CHAR (32)    = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 instrumentation. Boilerplate: copied verbatim from templates/procedure.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[auth].[uspSaveUser]')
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
    SET @KeyParameters = CONCAT (N'AppUserId=', @appUserId, N', RoleCode=', @roleCode, N', IsActive=', @isActive);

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

        -- Bootstrap: the very first user may be created with no signed-in actor, so a new database can be
        -- given its first administrator. After that, only a role with the manageUsers permission may save users.
        IF EXISTS (SELECT 1 FROM auth.appUser WHERE isDeleted = 0)
           AND auth.udfActorCan ('manageUsers') = 0
        BEGIN
            ;THROW 50102, N'Your role does not permit user administration.', 1;
        END;

        DECLARE @roleId INT = (SELECT roleId FROM auth.role WHERE roleCode = @roleCode AND isDeleted = 0)
              , @privilegeChanged BIT = 0
              , @sessionsEnded    INT = 0;

        IF @roleId IS NULL
        BEGIN
            ;THROW 50103, N'Unknown role.', 1;
        END;

        -- No escalation: without manageRoles, a user administrator may give only a role within their own, and may
        -- change only a user whose current role is within their own (so they cannot demote someone above them either).
        DECLARE @actorRoleId INT = (SELECT roleId FROM auth.appUser
                                     WHERE appUserId = TRY_CAST (SESSION_CONTEXT (N'AppUserId') AS INT) AND isDeleted = 0);
        IF @actorRoleId IS NOT NULL AND auth.udfActorCan ('manageRoles') = 0
        BEGIN
            IF auth.udfRoleIsWithin (@roleId, @actorRoleId) = 0
            BEGIN
                ;THROW 50102, N'You can only assign roles that grant no more than your own role.', 1;
            END;
            IF @appUserId IS NOT NULL
               AND auth.udfRoleIsWithin ((SELECT roleId FROM auth.appUser WHERE appUserId = @appUserId AND isDeleted = 0), @actorRoleId) = 0
            BEGIN
                ;THROW 50102, N'This user''s role grants more than your own, so you cannot change their account.', 1;
            END;
        END;

        IF EXISTS (SELECT 1 FROM auth.appUser
                    WHERE userName = @userName AND isDeleted = 0
                      AND (@appUserId IS NULL OR appUserId <> @appUserId))
        BEGIN
            ;THROW 50103, N'That user name is already in use.', 1;
        END;

        IF @appUserId IS NULL
        BEGIN
            INSERT auth.appUser (userName, displayName, email, jobTitle, roleId, isActive)
            VALUES (@userName, @displayName, @email, @jobTitle, @roleId, @isActive);

            SET @appUserId = SCOPE_IDENTITY ();
        END
        ELSE
        BEGIN
            -- An administrator cannot disable their own account or take away their own user administration.
            IF @appUserId = TRY_CAST (SESSION_CONTEXT (N'AppUserId') AS INT)
               AND (@isActive = 0 OR NOT EXISTS (SELECT 1 FROM auth.rolePermission AS rp JOIN auth.permission AS pm ON pm.permissionId = rp.permissionId
                                              WHERE rp.roleId = @roleId AND rp.isDeleted = 0 AND pm.isDeleted = 0 AND pm.permissionCode = 'manageUsers'))
            BEGIN
                ;THROW 50103, N'You cannot disable your own account or remove your own user administration role.', 1;
            END;

            IF EXISTS (SELECT 1 FROM auth.appUser
                        WHERE appUserId = @appUserId AND isDeleted = 0
                          AND (roleId IS DISTINCT FROM @roleId OR isActive IS DISTINCT FROM @isActive))
            BEGIN
                SET @privilegeChanged = 1;
            END;

            UPDATE auth.appUser
               SET userName    = @userName
                 , displayName = @displayName
                 , email       = @email
                 , jobTitle    = @jobTitle
                 , roleId      = @roleId
                 , isActive    = @isActive
             WHERE appUserId = @appUserId
               AND isDeleted = 0
               AND (   userName    IS DISTINCT FROM @userName
                    OR displayName IS DISTINCT FROM @displayName
                    OR email       IS DISTINCT FROM @email
                    OR jobTitle    IS DISTINCT FROM @jobTitle
                    OR roleId      IS DISTINCT FROM @roleId
                    OR isActive    IS DISTINCT FROM @isActive);

            IF NOT EXISTS (SELECT 1 FROM auth.appUser WHERE appUserId = @appUserId AND isDeleted = 0)
            BEGIN
                ;THROW 50100, N'User not found.', 1;
            END;
        END;

        -- A change to what the user may do ends their sessions, so the change takes effect at once and the user signs in
        -- again (with a new session) rather than carrying old permissions in a cookie. @keepSessionToken spares the
        -- administrator's own session when they edit themselves.
        IF @privilegeChanged = 1
        BEGIN
            UPDATE auth.userSession
               SET endedUtc      = SYSUTCDATETIME ()
                 , endReasonCode = 'PRIVILEGE_CHANGE'
             WHERE appUserId = @appUserId
               AND endedUtc IS NULL
               AND isDeleted = 0
               AND sessionToken IS DISTINCT FROM @keepSessionToken;

            SET @sessionsEnded = @@ROWCOUNT;
        END;

        SET @Comments = CONCAT (N'Saved user ', @appUserId, N' with role ', @roleId, N'; ', @sessionsEnded, N' session(s) ended.');

        SELECT @appUserId AS appUserId, @sessionsEnded AS sessionsEnded;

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
    , @ObjectName  = N'uspSaveUser'
    , @Description = N'Creates or updates a user: profile, role and active flag. Jurisdiction comes from the role.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON auth.uspSaveUser TO applicationRole;
END;
GO
