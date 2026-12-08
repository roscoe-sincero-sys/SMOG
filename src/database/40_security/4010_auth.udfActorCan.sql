SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   auth.udfActorCan
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Returns 1 when the acting application user holds the named permission through their role, otherwise 0.
Permissions are stored in auth.permission and assigned through auth.rolePermission. Module write permissions such as
financials.update also require read and the module's screen permission. allCounties checks the role's jurisdiction flag.

========================================================================================================================
Requirements and Key Dependencies:

auth.appUser, auth.role, auth.rolePermission, auth.permission. The acting user is SESSION_CONTEXT (N'AppUserId'), which the web application sets read-only
on every connection it opens for a signed-in user.

========================================================================================================================
Notes:

Procedures call this to enforce authorization in the database as well as in the application, so a defect in a
controller cannot grant a permission the role does not hold. No session context, an unknown user, a disabled user or a
soft-deleted role all return 0. An unknown permission name returns 0 rather than raising, so a typo fails closed.

========================================================================================================================
Example Usage and Performance:

if auth.udfActorCan ('approve') = 0 throw 50102, N'Approver role required.', 1;

Seeks on auth.appUser, auth.role and UX_auth_rolePermission_RolePermission per call. Called once per procedure, not per row.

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
Description:	Added read, insert, update, delete and manageRoles; edit now means insert or update (canEdit is superseded).

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC-2
Description:	Permissions come from auth.rolePermission (table-driven) instead of flags on auth.role.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER FUNCTION auth.udfActorCan
(
    @permission VARCHAR (30)
)
RETURNS BIT
AS
BEGIN
    DECLARE @result BIT = 0;
    DECLARE @separator INT = CHARINDEX ('.', @permission);
    DECLARE @module VARCHAR (30) = CASE WHEN @separator > 0
                                            AND SUBSTRING (@permission, @separator + 1, 30) IN ('insert', 'update', 'delete')
                                       THEN LEFT (@permission, GREATEST (@separator - 1, 0)) END;

    -- Jurisdiction stays a flag on the role; every other permission is a row in auth.rolePermission.
    SELECT @result = CASE
                         WHEN @permission = 'allCounties' THEN r.seesAllCounties
                         WHEN EXISTS (SELECT 1
                                        FROM auth.rolePermission AS rp
                                        JOIN auth.permission     AS p ON p.permissionId = rp.permissionId AND p.isDeleted = 0
                                       WHERE rp.roleId    = r.roleId
                                         AND rp.isDeleted = 0
                                         AND p.permissionCode = @permission)
                              AND (@module IS NULL OR 2 = (SELECT COUNT (*)
                                                           FROM auth.rolePermission AS rp
                                                           JOIN auth.permission AS p ON p.permissionId = rp.permissionId AND p.isDeleted = 0
                                                          WHERE rp.roleId = r.roleId AND rp.isDeleted = 0
                                                            AND p.permissionCode IN ('read', @module))) THEN 1
                         ELSE 0
                     END
      FROM auth.appUser AS u
      JOIN auth.role    AS r ON r.roleId = u.roleId AND r.isDeleted = 0
     WHERE u.appUserId = TRY_CAST (SESSION_CONTEXT (N'AppUserId') AS INT)
       AND u.isDeleted = 0
       AND u.isActive  = 1;

    RETURN COALESCE (@result, 0);
END;
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'FUNCTION'
    , @ObjectName  = N'udfActorCan'
    , @Description = N'Checks the named permission for the acting application user. A module write also requires read and access to that module.';
GO
