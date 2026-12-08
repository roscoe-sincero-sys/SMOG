SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.vwViolation
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Active notices of violation. Read path over dbo.violation with the soft-delete filter applied in one place.

========================================================================================================================
Requirements and Key Dependencies:

dbo.violation

========================================================================================================================
Notes:

Soft delete is enforced here; procedures read through this view rather than the base table. Row-level security on the
base table, where one applies, filters this view too.

========================================================================================================================
Example Usage and Performance:

select * from dbo.vwViolation;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER VIEW dbo.vwViolation
AS
SELECT
      x.violationId
    , x.violationNumber
    , x.permitId
    , x.reason
    , x.penaltyAmount
    , x.violationStatusCode
    , x.issuedDate
    , x.dueDate
    , x.resolvedDate
    , x.submissionKey
    , x.createdBy
    , x.createdDateUtc
    , x.modifiedBy
    , x.modifiedDateUtc
FROM dbo.violation AS x
WHERE x.isDeleted = 0;
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'VIEW'
    , @ObjectName  = N'vwViolation'
    , @Description = N'Active notices of violation. Soft-delete filter applied; read path over dbo.violation.';
GO
