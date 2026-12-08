SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspGetLookups
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Returns the reference lists the forms need: counties, permit and license workflow steps, licenses, and staff who can be assigned as reviewers.

========================================================================================================================
Requirements and Key Dependencies:

dbo.vwCounty, dbo.vwPermitStatus, dbo.vwLicenseStatus, dbo.vwLicense, auth.appUser, auth.role

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Five result sets, in the order listed in the description.

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspGetLookups;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC-2
Description:	Reviewers are users whose role holds the update permission (auth.rolePermission) instead of canEdit.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspGetLookups
      @countiesOnly BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspGetLookups]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'CountiesOnly=', @countiesOnly);

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        SELECT countyId, countyName, fipsCode FROM dbo.vwCounty ORDER BY countyName;
        IF @countiesOnly = 1 RETURN 0;

        SELECT permitStatusId, statusCode, statusName, sortOrder, requiresApprover FROM dbo.vwPermitStatus ORDER BY sortOrder;

        SELECT licenseStatusId, statusCode, statusName, sortOrder, requiresApprover FROM dbo.vwLicenseStatus ORDER BY sortOrder;

        SELECT l.licenseId, l.licenseNumber, l.companyName
          FROM dbo.vwLicense AS l
         ORDER BY l.companyName, l.licenseId;

        SELECT u.appUserId, u.displayName
          FROM auth.appUser AS u
          JOIN auth.role    AS r ON r.roleId = u.roleId AND r.isDeleted = 0
         WHERE u.isDeleted = 0 AND u.isActive = 1
           AND 3 = (SELECT COUNT (*) FROM auth.rolePermission AS rp JOIN auth.permission AS pm ON pm.permissionId = rp.permissionId
                     WHERE rp.roleId = r.roleId AND rp.isDeleted = 0 AND pm.isDeleted = 0
                       AND pm.permissionCode IN ('read', 'permits', 'permits.update'))
         ORDER BY u.displayName;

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
      @SchemaName  = N'dbo'
    , @ObjectType  = N'PROCEDURE'
    , @ObjectName  = N'uspGetLookups'
    , @Description = N'Returns the reference lists the forms need: counties, permit and license workflow steps, licenses, and staff who can be assigned as reviewers.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspGetLookups TO applicationRole;
END;
GO
