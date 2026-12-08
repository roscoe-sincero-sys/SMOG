SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   auth.udfRoleIsWithin
Author:       SMOG development team
CreateDate:   2026-12-05
========================================================================================================================
Description:

Returns 1 when a role grants nothing beyond another role: every permission it holds, the other holds too, and its
jurisdiction lies inside the other's (all counties covers everything; a county list covers only those counties).

========================================================================================================================
Requirements and Key Dependencies:

auth.role, auth.roleCounty, auth.rolePermission.

========================================================================================================================
Notes:

Guards against privilege escalation in user administration. A user who may manage users but not roles (the Program
Manager in requirements/RBAC.txt) may assign only roles within their own, and may change only users whose current role
is within their own, so they cannot raise themselves or anyone else above their own access, or demote an
administrator. Holders of manageRoles are exempt; they define the roles. A missing or soft-deleted role returns 0.

========================================================================================================================
Example Usage and Performance:

select auth.udfRoleIsWithin (3, 2);   -- is role 3 within role 2?

Two seeks on PK_auth_role and range reads of UX_auth_rolePermission_RolePermission and UX_auth_roleCounty_RoleCounty. Called once or twice per user save.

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
Description:	Compares the roles' rows in auth.rolePermission instead of flags.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER FUNCTION auth.udfRoleIsWithin
(
      @roleId      INT
    , @limitRoleId INT
)
RETURNS BIT
AS
BEGIN
    DECLARE @result BIT = 0;

    SELECT @result = CASE
                         -- A permission the role holds that the limit role does not.
                         WHEN EXISTS (SELECT 1
                                        FROM auth.rolePermission AS rp
                                       WHERE rp.roleId = r.roleId
                                         AND rp.isDeleted = 0
                                         AND NOT EXISTS (SELECT 1
                                                           FROM auth.rolePermission AS lp
                                                          WHERE lp.roleId       = l.roleId
                                                            AND lp.permissionId = rp.permissionId
                                                            AND lp.isDeleted    = 0)) THEN 0
                         -- Jurisdiction: all counties covers everything; a list covers only its counties.
                         WHEN l.seesAllCounties = 1 THEN 1
                         WHEN r.seesAllCounties = 1 THEN 0
                         WHEN EXISTS (SELECT 1
                                        FROM auth.roleCounty AS rc
                                       WHERE rc.roleId = r.roleId
                                         AND rc.isDeleted = 0
                                         AND NOT EXISTS (SELECT 1
                                                           FROM auth.roleCounty AS lc
                                                          WHERE lc.roleId    = l.roleId
                                                            AND lc.countyId  = rc.countyId
                                                            AND lc.isDeleted = 0)) THEN 0
                         ELSE 1
                     END
      FROM auth.role AS r
     CROSS JOIN auth.role AS l
     WHERE r.roleId    = @roleId
       AND l.roleId    = @limitRoleId
       AND r.isDeleted = 0
       AND l.isDeleted = 0;

    RETURN COALESCE (@result, 0);
END;
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'FUNCTION'
    , @ObjectName  = N'udfRoleIsWithin'
    , @Description = N'Returns 1 when role @roleId grants nothing beyond role @limitRoleId: no permission the other lacks, and a jurisdiction inside the other''s. Stops user administrators without manageRoles from assigning broader roles than their own.';
GO
