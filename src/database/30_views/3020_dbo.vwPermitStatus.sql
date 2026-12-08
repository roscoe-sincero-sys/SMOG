SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.vwPermitStatus
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Active permit workflow steps. Read path over dbo.permitStatus with the soft-delete filter applied in one place.

========================================================================================================================
Requirements and Key Dependencies:

dbo.permitStatus

========================================================================================================================
Notes:

Soft delete is enforced here; procedures read through this view rather than the base table. Row-level security on the
base table, where one applies, filters this view too.

========================================================================================================================
Example Usage and Performance:

select * from dbo.vwPermitStatus;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER VIEW dbo.vwPermitStatus
AS
SELECT
      x.permitStatusId
    , x.statusCode
    , x.statusName
    , x.sortOrder
    , x.requiresApprover
    , x.createdBy
    , x.createdDateUtc
    , x.modifiedBy
    , x.modifiedDateUtc
FROM dbo.permitStatus AS x
WHERE x.isDeleted = 0;
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'VIEW'
    , @ObjectName  = N'vwPermitStatus'
    , @Description = N'Active permit workflow steps. Soft-delete filter applied; read path over dbo.permitStatus.';
GO
