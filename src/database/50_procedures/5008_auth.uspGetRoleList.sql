SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   auth.uspGetRoleList
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Lists the application roles and their permissions.

========================================================================================================================
Requirements and Key Dependencies:

auth.role, auth.roleCounty, auth.rolePermission, auth.permission, auth.appUser, dbo.county, auth.udfActorCan, auth.udfRoleIsWithin

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec auth.uspGetRoleList;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC
Description:	Returns the RBAC permissions, jurisdiction, user count and whether the caller may assign the role; needs
				manageRoles or manageUsers.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC-2
Description:	Permissions come as a second result set (roleId, permissionCode) from auth.rolePermission instead of flag columns.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE auth.uspGetRoleList
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[auth].[uspGetRoleList]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = N'(none)';

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        -- The Roles screen (manageRoles) and the Users screen (manageUsers).
        IF auth.udfActorCan ('manageRoles') = 0 AND auth.udfActorCan ('manageUsers') = 0
        BEGIN
            ;THROW 50102, N'Your role does not permit user or role administration.', 1;
        END;

        DECLARE @actorRoleId INT = (SELECT roleId FROM auth.appUser
                                     WHERE appUserId = TRY_CAST (SESSION_CONTEXT (N'AppUserId') AS INT) AND isDeleted = 0);

        SELECT r.roleId
             , r.roleCode
             , r.roleName
             , r.roleDescription
             , r.seesAllCounties
             , CASE WHEN r.seesAllCounties = 1 THEN N'All counties'
                    ELSE COALESCE ((SELECT STRING_AGG (c.countyName, N', ') WITHIN GROUP (ORDER BY c.countyName)
                                      FROM auth.roleCounty AS rc
                                      JOIN dbo.county      AS c ON c.countyId = rc.countyId AND c.isDeleted = 0
                                     WHERE rc.roleId = r.roleId AND rc.isDeleted = 0), N'No counties')
               END AS jurisdiction
             , (SELECT COUNT (*) FROM auth.appUser AS u WHERE u.roleId = r.roleId AND u.isDeleted = 0) AS userCount
             -- Whether the caller may give this role to a user: anyone with manageRoles; otherwise only roles within
             -- the caller's own (auth.udfRoleIsWithin).
             , CAST (CASE WHEN auth.udfActorCan ('manageRoles') = 1 THEN 1
                          ELSE auth.udfRoleIsWithin (r.roleId, @actorRoleId) END AS BIT) AS isAssignable
          FROM auth.role AS r
         WHERE r.isDeleted = 0
         ORDER BY r.roleName, r.roleId;

        -- Which permissions each role holds.
        SELECT rp.roleId, pm.permissionCode
          FROM auth.rolePermission AS rp
          JOIN auth.role           AS r  ON r.roleId = rp.roleId AND r.isDeleted = 0
          JOIN auth.permission     AS pm ON pm.permissionId = rp.permissionId AND pm.isDeleted = 0
         WHERE rp.isDeleted = 0;

        -- =========================================================================================
        -- ===== End of the procedure's own work. ===================================================
        -- =========================================================================================

    END TRY
    BEGIN CATCH

        SELECT @ErrorNumber = ERROR_NUMBER ()
             , @ErrorProc   = ERROR_PROCEDURE ()
             , @ErrorLine   = ERROR_LINE ()
             , @ErrorMsg    = ERROR_MESSAGE ()
                            + N' (error '  + CAST (ERROR_NUMBER () AS NVARCHAR (11))
                            + N', line '   + CAST (ERROR_LINE ()   AS NVARCHAR (11)) + N')';

        EXEC logs.uspRecordExecutionError
              @ProcedureName   = @ProcName
            , @KeyParameters   = @KeyParameters
            , @ExecutionLogId  = NULL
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
    , @ObjectName  = N'uspGetRoleList'
    , @Description = N'Lists the application roles and their permissions.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON auth.uspGetRoleList TO applicationRole;
END;
GO
