SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.vwCounty
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Active Maryland counties. Read path over dbo.county with the soft-delete filter applied in one place.

========================================================================================================================
Requirements and Key Dependencies:

dbo.county

========================================================================================================================
Notes:

Soft delete is enforced here; procedures read through this view rather than the base table. Row-level security on the
base table, where one applies, filters this view too.

========================================================================================================================
Example Usage and Performance:

select * from dbo.vwCounty;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER VIEW dbo.vwCounty
AS
SELECT
      x.countyId
    , x.countyName
    , x.fipsCode
    , x.createdBy
    , x.createdDateUtc
    , x.modifiedBy
    , x.modifiedDateUtc
FROM dbo.county AS x
WHERE x.isDeleted = 0;
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'VIEW'
    , @ObjectName  = N'vwCounty'
    , @Description = N'Active Maryland counties. Soft-delete filter applied; read path over dbo.county.';
GO
