/*
    Row-level security for SMOG.

    WHAT IT DOES. A user sees records only if their role holds the read permission (a row in auth.rolePermission),
    and only within the role's jurisdiction (permission 9): every county when seesAllCounties = 1, otherwise the
    counties listed for the role in auth.roleCounty. That covers permits and the bonds, violations, annual reports, blast
    records and fee receipts that belong to them. Licenses carry no county, so they need the read permission only. The
    acting user is
    SESSION_CONTEXT (N'AppUserId'), which the web application sets with @read_only = 1 on every connection it opens
    for a signed-in user, so a later statement on the same connection cannot impersonate someone else.

    FILTER predicates hide rows from SELECT, UPDATE and DELETE. BLOCK predicates (AFTER INSERT, AFTER UPDATE) refuse a
    write that would create or move a row into a county the user cannot see -- the write fails with error 33504.

    MAINTENANCE ACCESS. A connection with no AppUserId is refused everything unless it is db_owner, so a DBA, a
    deployment or a data fix run as db_owner keeps full access while the application's own login (applicationRole,
    not db_owner) sees nothing until a user is signed in.

    THE PERMIT PREDICATE IS ALTERED FIRST. Older deployments had it call the county predicate, which schema-binds the two;
    altering it first removes that binding before the county predicate is altered.

    WHY THIS SCRIPT DROPS AND RECREATES THE POLICY. A security policy is created WITH SCHEMABINDING, which binds the
    predicate functions: CREATE OR ALTER FUNCTION then fails with error 3729 for as long as the policy exists. So the
    re-runnable form is: drop the policy (it holds no data), alter the functions, recreate the policy -- all inside one
    transaction, so a failure part way leaves the previous policy in place rather than leaving the tables unprotected.
    sqlcmd -b (as deploy.ps1 runs it) stops at the first error and the open transaction rolls back when the session
    ends.
*/
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

BEGIN TRANSACTION;

IF EXISTS (SELECT 1 FROM sys.security_policies WHERE name = N'rowAccessPolicy' AND schema_id = SCHEMA_ID (N'auth'))
BEGIN
    DROP SECURITY POLICY auth.rowAccessPolicy;
END;
GO

/***********************************************************************************************************************
ObjectName:   auth.tvfPermitAccessPredicate
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Row-level security predicate for tables that belong to a permit: returns one row when the acting user may see the
permit's county and the role has the read permission. A NULL permitId (a fee receipt not tied to a permit) needs the
read permission only.

========================================================================================================================
Requirements and Key Dependencies:

dbo.permit, auth.appUser, auth.role, auth.roleCounty, auth.rolePermission, auth.permission. Used by auth.rowAccessPolicy on dbo.bond, dbo.violation,
dbo.annualReport, dbo.blastRecord and dbo.feeReceipt.

========================================================================================================================
Notes:

The county rule is the same as auth.tvfCountyAccessPredicate's, written out here rather than called. Calling it would
schema-bind this function to that one, and CREATE OR ALTER of the county predicate would then fail with error 3729 on
every re-run. Keep the two rules identical when changing either. The county test is applied explicitly rather than
relying on dbo.permit's own filter predicate, so the result does not depend on how SQL Server treats a predicate
function that reads another protected table.

========================================================================================================================
Example Usage and Performance:

select * from auth.tvfPermitAccessPredicate (1);

One clustered-index seek on dbo.permit plus the county predicate.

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
Description:	Jurisdiction comes from the role (auth.roleCounty) instead of the user, and the read permission is required.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC-2
Description:	The read permission comes from auth.rolePermission instead of auth.role.canRead.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER FUNCTION auth.tvfPermitAccessPredicate
(
    @permitId INT
)
RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
    SELECT 1 AS accessResult
     WHERE (SESSION_CONTEXT (N'AppUserId') IS NULL AND IS_MEMBER (N'db_owner') = 1)
        OR EXISTS (SELECT 1
                     FROM auth.appUser AS u
                     JOIN auth.role    AS r ON r.roleId = u.roleId
                    WHERE u.appUserId = CAST (SESSION_CONTEXT (N'AppUserId') AS INT)
                      AND u.isDeleted = 0
                      AND u.isActive  = 1
                      AND r.isDeleted = 0
                      AND EXISTS (SELECT 1
                                    FROM auth.rolePermission AS rp
                                    JOIN auth.permission     AS pm ON pm.permissionId = rp.permissionId
                                   WHERE rp.roleId = r.roleId AND rp.isDeleted = 0
                                     AND pm.permissionCode = 'read' AND pm.isDeleted = 0)
                      AND (   @permitId IS NULL
                           OR r.seesAllCounties = 1
                           OR EXISTS (SELECT 1
                                        FROM dbo.permit      AS p
                                        JOIN auth.roleCounty AS rc ON rc.countyId = p.countyId
                                       WHERE p.permitId   = @permitId
                                         AND rc.roleId    = r.roleId
                                         AND rc.isDeleted = 0)));
GO

/***********************************************************************************************************************
ObjectName:   auth.tvfCountyAccessPredicate
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Row-level security predicate: returns one row when the acting user may see records in the given county.

========================================================================================================================
Requirements and Key Dependencies:

auth.appUser, auth.role, auth.roleCounty, auth.rolePermission, auth.permission. Used by auth.rowAccessPolicy on dbo.permit, and by
auth.tvfPermitAccessPredicate for the permit's child tables.

========================================================================================================================
Notes:

Access is granted when (a) there is no AppUserId in session context and the caller is db_owner (maintenance), or
(b) the acting user is active, their role has the read permission, and the role's jurisdiction covers the county:
seesAllCounties = 1, or the county is listed for the role in auth.roleCounty.
Inline and schema-bound, as security policies require; the optimizer folds it into each query that touches a protected
table.

========================================================================================================================
Example Usage and Performance:

select * from auth.tvfCountyAccessPredicate (23);

Seeks on PK_auth_appUser, PK_auth_role and UX_auth_roleCounty_RoleCounty.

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
Description:	Jurisdiction comes from the role (auth.roleCounty) instead of the user, and the read permission is required.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC-2
Description:	The read permission comes from auth.rolePermission instead of auth.role.canRead.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER FUNCTION auth.tvfCountyAccessPredicate
(
    @countyId INT
)
RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
    SELECT 1 AS accessResult
     WHERE (SESSION_CONTEXT (N'AppUserId') IS NULL AND IS_MEMBER (N'db_owner') = 1)
        OR EXISTS (SELECT 1
                     FROM auth.appUser AS u
                     JOIN auth.role    AS r ON r.roleId = u.roleId
                    WHERE u.appUserId = CAST (SESSION_CONTEXT (N'AppUserId') AS INT)
                      AND u.isDeleted = 0
                      AND u.isActive  = 1
                      AND r.isDeleted = 0
                      AND EXISTS (SELECT 1
                                    FROM auth.rolePermission AS rp
                                    JOIN auth.permission     AS pm ON pm.permissionId = rp.permissionId
                                   WHERE rp.roleId = r.roleId AND rp.isDeleted = 0
                                     AND pm.permissionCode = 'read' AND pm.isDeleted = 0)
                      AND (   r.seesAllCounties = 1
                           OR EXISTS (SELECT 1
                                        FROM auth.roleCounty AS rc
                                       WHERE rc.roleId    = r.roleId
                                         AND rc.countyId  = @countyId
                                         AND rc.isDeleted = 0)));

GO

/***********************************************************************************************************************
ObjectName:   auth.tvfReadAccessPredicate
Author:       SMOG development team
CreateDate:   2026-12-05
========================================================================================================================
Description:

Row-level security predicate for records with no county (licenses): returns one row when the acting user's role has
the read permission.

========================================================================================================================
Requirements and Key Dependencies:

auth.appUser, auth.role, auth.rolePermission, auth.permission. Used by auth.rowAccessPolicy on dbo.license.

========================================================================================================================
Notes:

@recordId is not used: a security predicate must take a column, and the rule does not depend on which record. Same
maintenance rule as the other predicates (db_owner with no AppUserId).

========================================================================================================================
Example Usage and Performance:

select * from auth.tvfReadAccessPredicate (1);

One seek on PK_auth_appUser and one on PK_auth_role.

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
Description:	The read permission comes from auth.rolePermission instead of auth.role.canRead.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER FUNCTION auth.tvfReadAccessPredicate
(
    @recordId INT
)
RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
    SELECT 1 AS accessResult
     WHERE (SESSION_CONTEXT (N'AppUserId') IS NULL AND IS_MEMBER (N'db_owner') = 1)
        OR EXISTS (SELECT 1
                     FROM auth.appUser AS u
                     JOIN auth.role    AS r ON r.roleId = u.roleId
                    WHERE u.appUserId = CAST (SESSION_CONTEXT (N'AppUserId') AS INT)
                      AND u.isDeleted = 0
                      AND u.isActive  = 1
                      AND r.isDeleted = 0
                      AND EXISTS (SELECT 1
                                    FROM auth.rolePermission AS rp
                                    JOIN auth.permission     AS pm ON pm.permissionId = rp.permissionId
                                   WHERE rp.roleId = r.roleId AND rp.isDeleted = 0
                                     AND pm.permissionCode = 'read' AND pm.isDeleted = 0));
GO

EXEC (N'
CREATE SECURITY POLICY auth.rowAccessPolicy
    ADD FILTER PREDICATE auth.tvfCountyAccessPredicate (countyId) ON dbo.permit,
    ADD BLOCK  PREDICATE auth.tvfCountyAccessPredicate (countyId) ON dbo.permit AFTER INSERT,
    ADD BLOCK  PREDICATE auth.tvfCountyAccessPredicate (countyId) ON dbo.permit AFTER UPDATE,
    ADD FILTER PREDICATE auth.tvfPermitAccessPredicate (permitId) ON dbo.bond,
    ADD BLOCK  PREDICATE auth.tvfPermitAccessPredicate (permitId) ON dbo.bond AFTER INSERT,
    ADD BLOCK  PREDICATE auth.tvfPermitAccessPredicate (permitId) ON dbo.bond AFTER UPDATE,
    ADD FILTER PREDICATE auth.tvfPermitAccessPredicate (permitId) ON dbo.violation,
    ADD BLOCK  PREDICATE auth.tvfPermitAccessPredicate (permitId) ON dbo.violation AFTER INSERT,
    ADD BLOCK  PREDICATE auth.tvfPermitAccessPredicate (permitId) ON dbo.violation AFTER UPDATE,
    ADD FILTER PREDICATE auth.tvfPermitAccessPredicate (permitId) ON dbo.annualReport,
    ADD BLOCK  PREDICATE auth.tvfPermitAccessPredicate (permitId) ON dbo.annualReport AFTER INSERT,
    ADD BLOCK  PREDICATE auth.tvfPermitAccessPredicate (permitId) ON dbo.annualReport AFTER UPDATE,
    ADD FILTER PREDICATE auth.tvfPermitAccessPredicate (permitId) ON dbo.blastRecord,
    ADD BLOCK  PREDICATE auth.tvfPermitAccessPredicate (permitId) ON dbo.blastRecord AFTER INSERT,
    ADD BLOCK  PREDICATE auth.tvfPermitAccessPredicate (permitId) ON dbo.blastRecord AFTER UPDATE,
    ADD FILTER PREDICATE auth.tvfPermitAccessPredicate (permitId) ON dbo.feeReceipt,
    ADD BLOCK  PREDICATE auth.tvfPermitAccessPredicate (permitId) ON dbo.feeReceipt AFTER INSERT,
    ADD BLOCK  PREDICATE auth.tvfPermitAccessPredicate (permitId) ON dbo.feeReceipt AFTER UPDATE,
    ADD FILTER PREDICATE auth.tvfReadAccessPredicate (licenseId) ON dbo.license,
    ADD BLOCK  PREDICATE auth.tvfReadAccessPredicate (licenseId) ON dbo.license AFTER INSERT,
    ADD BLOCK  PREDICATE auth.tvfReadAccessPredicate (licenseId) ON dbo.license AFTER UPDATE
    WITH (STATE = ON, SCHEMABINDING = ON);
');
GO

COMMIT TRANSACTION;
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'FUNCTION'
    , @ObjectName  = N'tvfCountyAccessPredicate'
    , @Description = N'Row-level security predicate: one row when the acting user''s (SESSION_CONTEXT AppUserId) role has the read permission and its jurisdiction covers the county, or for db_owner maintenance connections with no AppUserId.';
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'FUNCTION'
    , @ObjectName  = N'tvfPermitAccessPredicate'
    , @Description = N'Row-level security predicate for permit child tables: one row when the acting user''s role has the read permission and its jurisdiction covers the permit''s county (or permitId is NULL).';
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'auth'
    , @ObjectType  = N'FUNCTION'
    , @ObjectName  = N'tvfReadAccessPredicate'
    , @Description = N'Row-level security predicate for records with no county (licenses): one row when the acting user''s role has the read permission, or for db_owner maintenance connections with no AppUserId.';
GO
