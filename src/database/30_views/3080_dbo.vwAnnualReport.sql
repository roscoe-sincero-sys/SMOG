SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.vwAnnualReport
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Active annual reports. Read path over dbo.annualReport with the soft-delete filter applied in one place.

========================================================================================================================
Requirements and Key Dependencies:

dbo.annualReport

========================================================================================================================
Notes:

Soft delete is enforced here; procedures read through this view rather than the base table. Row-level security on the
base table, where one applies, filters this view too.

========================================================================================================================
Example Usage and Performance:

select * from dbo.vwAnnualReport;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER VIEW dbo.vwAnnualReport
AS
SELECT
      x.annualReportId
    , x.permitId
    , x.reportYear
    , x.receivedDate
    , x.tonsMined
    , x.mineralValue
    , x.acresDisturbed
    , x.acresReclaimed
    , x.reportStatusCode
    , x.createdBy
    , x.createdDateUtc
    , x.modifiedBy
    , x.modifiedDateUtc
FROM dbo.annualReport AS x
WHERE x.isDeleted = 0;
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'VIEW'
    , @ObjectName  = N'vwAnnualReport'
    , @Description = N'Active annual reports. Soft-delete filter applied; read path over dbo.annualReport.';
GO
