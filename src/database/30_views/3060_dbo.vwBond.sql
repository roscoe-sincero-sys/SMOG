SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.vwBond
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Active bonds. Read path over dbo.bond with the soft-delete filter applied in one place.

========================================================================================================================
Requirements and Key Dependencies:

dbo.bond

========================================================================================================================
Notes:

Soft delete is enforced here; procedures read through this view rather than the base table. Row-level security on the
base table, where one applies, filters this view too.

========================================================================================================================
Example Usage and Performance:

select * from dbo.vwBond;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER VIEW dbo.vwBond
AS
SELECT
      x.bondId
    , x.bondNumber
    , x.permitId
    , x.bondAmount
    , x.issuedBy
    , x.bondTypeCode
    , x.actionTypeCode
    , x.issueDate
    , x.bondStatusCode
    , x.decisionCode
    , x.replacementDueDate
    , x.createdBy
    , x.createdDateUtc
    , x.modifiedBy
    , x.modifiedDateUtc
FROM dbo.bond AS x
WHERE x.isDeleted = 0;
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'VIEW'
    , @ObjectName  = N'vwBond'
    , @Description = N'Active bonds. Soft-delete filter applied; read path over dbo.bond.';
GO
