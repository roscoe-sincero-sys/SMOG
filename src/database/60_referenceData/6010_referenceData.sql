/*
    Reference data: roles, Maryland counties, and the permit and license workflow steps.

    Re-runnable and converging: each MERGE inserts missing rows and updates a row only when a value actually differs
    (IS DISTINCT FROM), so a second run changes nothing and does not move modifiedDateUtc. Rows are never deleted.
    Roles are the exception: they are inserted when missing and never updated, because the Roles screen owns them.

    Demo business data (permits, licenses, bonds ...) is NOT loaded here: SSNs must be encrypted by the application, so
    the web application's development seeder loads the demo records through the same procedures the screens use.
*/
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

-- -------------------------------------------------------------------------------------------
-- Permission catalog (auth.permission): what roles are built from. Owned by the code, so it is
-- inserted and kept up to date here; a new module is a new row plus its screen in the application.
-- -------------------------------------------------------------------------------------------
MERGE auth.permission AS t
USING (VALUES
         ('read',        N'Read records',             N'See permits, licenses and everything under them, within the role''s jurisdiction.', 'RECORD', 10, NULL, NULL, NULL, NULL)
       , ('permits',     N'Permits',                  N'Process surface mine and oil & gas permits.',                    'SCREEN', 110, N'Core modules',        '/Permits',    'file_present',   'red')
       , ('licenses',    N'Licenses',                 N'Manage operator licensure and SL numbers.',                      'SCREEN', 120, N'Core modules',        '/Licenses',   'identification', 'blue')
       , ('financials',  N'Financials & Bonds',       N'Receipts, bond grace and the ledger.',                           'SCREEN', 130, N'Core modules',        '/Financials', 'attach_money',   'green')
       , ('compliance',  N'Compliance & Enforcement', N'Enforcement and field reports.',                                 'SCREEN', 140, N'Core modules',        '/Compliance', 'report',         'orange')
       , ('analytics',   N'Reports & GIS Site Map',   N'Production reports, expiring permits and the map of permitted sites.', 'SCREEN', 210, N'Analytics & spatial', '/Reports', 'map',         'purple')
       , ('dictionary',  N'Data Dictionary',          N'What each table and field in SMOG means.',                       'SCREEN', 310, N'Reference',           '/Dictionary', 'list',           'teal')
       , ('viewAudit',   N'Audit Log',                N'User activity, unusual activity and the health of audit logging.', 'SCREEN', 410, N'Administration',    '/Audit',      'security',       'gold')
       , ('manageUsers', N'Users',                    N'Accounts and the role each one holds.',                          'SCREEN', 420, N'Administration',      '/Users',      'people',         'slate')
       , ('manageRoles', N'Roles',                    N'SMOG configuration: roles, their permissions and their counties.', 'SCREEN', 430, N'Administration',    '/Roles',      'settings',       'slate')
       , ('revealPii',   N'Reveal SSN',               N'Show a full Social Security number. Each reveal is recorded and limited per day.', 'ACTION', 510, NULL, NULL, NULL, NULL)
       , ('approve',     N'Approve',                  N'Take MDE decision steps, and approve or release bonds.',         'ACTION', 520, NULL, NULL, NULL, NULL)
      ) AS s (permissionCode, permissionName, permissionDescription, categoryCode, sortOrder, navGroup, screenUrl, iconName, accentCode)
   ON t.permissionCode = s.permissionCode AND t.isDeleted = 0
WHEN MATCHED AND (   t.permissionName        IS DISTINCT FROM s.permissionName
                  OR t.permissionDescription IS DISTINCT FROM s.permissionDescription
                  OR t.categoryCode          IS DISTINCT FROM s.categoryCode
                  OR t.sortOrder             IS DISTINCT FROM s.sortOrder
                  OR t.navGroup              IS DISTINCT FROM s.navGroup
                  OR t.screenUrl             IS DISTINCT FROM s.screenUrl
                  OR t.iconName              IS DISTINCT FROM s.iconName
                  OR t.accentCode            IS DISTINCT FROM s.accentCode) THEN
    UPDATE SET permissionName = s.permissionName, permissionDescription = s.permissionDescription, categoryCode = s.categoryCode,
               sortOrder = s.sortOrder, navGroup = s.navGroup, screenUrl = s.screenUrl, iconName = s.iconName, accentCode = s.accentCode
WHEN NOT MATCHED BY TARGET THEN
    INSERT (permissionCode, permissionName, permissionDescription, categoryCode, sortOrder, navGroup, screenUrl, iconName, accentCode)
    VALUES (s.permissionCode, s.permissionName, s.permissionDescription, s.categoryCode, s.sortOrder, s.navGroup, s.screenUrl, s.iconName, s.accentCode);
GO

-- -------------------------------------------------------------------------------------------
-- Roles
-- -------------------------------------------------------------------------------------------
-- The roles of requirements/RBAC.txt. Inserted only when missing: from SMOG-RBAC on, roles belong to the Roles screen,
-- so a deployment never changes or restores a role an administrator has edited, renamed or deleted. (Before SMOG-RBAC
-- this MERGE also updated existing roles, which silently undid any change made by hand at the next deployment.)
--   permissions:     read update insert delete revealSsn viewAudit manageUsers approve allCounties manageRoles
MERGE auth.role AS t
USING (VALUES
         ('ADMIN',      N'Administrator',   N'Everything, including roles and SMOG configuration.',  1, 1, 1, 1, 1, 1, 1, 1, 1, 1)
       , ('MANAGER',    N'Program Manager', N'Approves, reveals SSNs, manages users and reads the audit log.', 1, 1, 1, 1, 1, 1, 1, 1, 1, 0)
       , ('SUPERVISOR', N'Supervisor',      N'Approves and reveals SSNs in every county.',             1, 1, 1, 1, 1, 0, 0, 1, 1, 0)
       , ('REVIEWER',   N'Staff',           N'Day-to-day work in Garrett and Allegany counties.',      1, 1, 1, 1, 0, 0, 0, 0, 0, 0)
       , ('AUDITOR',    N'Auditor',         N'Read-only, every county, and the audit log.',            1, 0, 0, 0, 0, 1, 0, 0, 1, 0)
      ) AS s (roleCode, roleName, roleDescription, canRead, canUpdate, canInsert, canDelete, canRevealPii, canViewAudit,
              canManageUsers, canApprove, seesAllCounties, canManageRoles)
   ON t.roleCode = s.roleCode
WHEN NOT MATCHED BY TARGET THEN
    INSERT (roleCode, roleName, roleDescription, canRead, canUpdate, canInsert, canDelete, canRevealPii, canViewAudit,
            canManageUsers, canApprove, seesAllCounties, canManageRoles)
    VALUES (s.roleCode, s.roleName, s.roleDescription, s.canRead, s.canUpdate, s.canInsert, s.canDelete, s.canRevealPii,
            s.canViewAudit, s.canManageUsers, s.canApprove, s.seesAllCounties, s.canManageRoles);
GO


-- -------------------------------------------------------------------------------------------
-- Maryland's 23 counties and Baltimore City
-- -------------------------------------------------------------------------------------------
MERGE dbo.county AS t
USING (VALUES
         (N'Allegany County', '24001'), (N'Anne Arundel County', '24003'), (N'Baltimore County', '24005')
       , (N'Calvert County', '24009'), (N'Caroline County', '24011'), (N'Carroll County', '24013')
       , (N'Cecil County', '24015'), (N'Charles County', '24017'), (N'Dorchester County', '24019')
       , (N'Frederick County', '24021'), (N'Garrett County', '24023'), (N'Harford County', '24025')
       , (N'Howard County', '24027'), (N'Kent County', '24029'), (N'Montgomery County', '24031')
       , (N'Prince George''s County', '24033'), (N'Queen Anne''s County', '24035'), (N'St. Mary''s County', '24037')
       , (N'Somerset County', '24039'), (N'Talbot County', '24041'), (N'Washington County', '24043')
       , (N'Wicomico County', '24045'), (N'Worcester County', '24047'), (N'Baltimore City', '24510')
      ) AS s (countyName, fipsCode)
   ON t.fipsCode = s.fipsCode AND t.isDeleted = 0
WHEN MATCHED AND t.countyName IS DISTINCT FROM s.countyName THEN
    UPDATE SET countyName = s.countyName
WHEN NOT MATCHED BY TARGET THEN
    INSERT (countyName, fipsCode) VALUES (s.countyName, s.fipsCode);
GO

-- -------------------------------------------------------------------------------------------
-- Permit workflow
-- -------------------------------------------------------------------------------------------
MERGE dbo.permitStatus AS t
USING (VALUES
         ('SUB',  N'Submission',       1, 0)
       , ('REV',  N'Staff Review',     2, 0)
       , ('FYID', N'FY ID Generation', 3, 0)
       , ('SITE', N'Site Details',     4, 0)
       , ('APPR', N'MDE Approval',     5, 0)
       , ('ISS',  N'Active/Issued',    6, 1)
       , ('DENIED',    N'Denied',     90, 1)
       , ('WITHDRAWN', N'Withdrawn',  91, 0)
       , ('EXPIRED',    N'Expired',     92, 0)
       , ('TERMINATED', N'Terminated',  93, 0)
       , ('REPLACED',   N'Superseded',  94, 0)
      ) AS s (statusCode, statusName, sortOrder, requiresApprover)
   ON t.statusCode = s.statusCode AND t.isDeleted = 0
WHEN MATCHED AND (   t.statusName       IS DISTINCT FROM s.statusName
                  OR t.sortOrder        IS DISTINCT FROM s.sortOrder
                  OR t.requiresApprover IS DISTINCT FROM s.requiresApprover) THEN
    UPDATE SET statusName = s.statusName, sortOrder = s.sortOrder, requiresApprover = s.requiresApprover
WHEN NOT MATCHED BY TARGET THEN
    INSERT (statusCode, statusName, sortOrder, requiresApprover) VALUES (s.statusCode, s.statusName, s.sortOrder, s.requiresApprover);
GO

-- -------------------------------------------------------------------------------------------
-- License workflow
-- -------------------------------------------------------------------------------------------
MERGE dbo.licenseStatus AS t
USING (VALUES
         ('SUB',  N'Submission',       1, 0)
       , ('REV',  N'Staff Review',     2, 0)
       , ('ASGN', N'Assign License #', 3, 0)
       , ('DEC',  N'MDE Decision',     4, 0)
       , ('ISS',  N'Issued/Closed',    5, 1)
       , ('DENIED',    N'Denied',     90, 1)
       , ('WITHDRAWN', N'Withdrawn',  91, 0)
       , ('EXPIRED',    N'Expired',     92, 0)
      ) AS s (statusCode, statusName, sortOrder, requiresApprover)
   ON t.statusCode = s.statusCode AND t.isDeleted = 0
WHEN MATCHED AND (   t.statusName       IS DISTINCT FROM s.statusName
                  OR t.sortOrder        IS DISTINCT FROM s.sortOrder
                  OR t.requiresApprover IS DISTINCT FROM s.requiresApprover) THEN
    UPDATE SET statusName = s.statusName, sortOrder = s.sortOrder, requiresApprover = s.requiresApprover
WHEN NOT MATCHED BY TARGET THEN
    INSERT (statusCode, statusName, sortOrder, requiresApprover) VALUES (s.statusCode, s.statusName, s.sortOrder, s.requiresApprover);
GO

-- -------------------------------------------------------------------------------------------
-- Role jurisdiction (after the counties exist)
-- -------------------------------------------------------------------------------------------
-- Staff's jurisdiction (RBAC.txt: Garrett, Allegany), only if the role has never had a county list. A database
-- converted from per-user counties already has one, and so does any role whose counties an administrator has set.
INSERT auth.roleCounty (roleId, countyId)
SELECT r.roleId, c.countyId
  FROM auth.role   AS r
  JOIN dbo.county  AS c ON c.countyName IN (N'Garrett County', N'Allegany County') AND c.isDeleted = 0
 WHERE r.roleCode = 'REVIEWER'
   AND r.isDeleted = 0
   AND r.seesAllCounties = 0
   AND NOT EXISTS (SELECT 1 FROM auth.roleCounty AS rc WHERE rc.roleId = r.roleId);
GO
