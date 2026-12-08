SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.vwBlastRecord
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Active blast records. Read path over dbo.blastRecord with the soft-delete filter applied in one place.

========================================================================================================================
Requirements and Key Dependencies:

dbo.blastRecord

========================================================================================================================
Notes:

Soft delete is enforced here; procedures read through this view rather than the base table. Row-level security on the
base table, where one applies, filters this view too.

========================================================================================================================
Example Usage and Performance:

select * from dbo.vwBlastRecord;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER VIEW dbo.vwBlastRecord
AS
SELECT
      x.blastRecordId
    , x.permitId
    , x.blastLocalDateTime
    , x.ppvPrimary
    , x.ppvSecondary
    , x.ppvTertiary
    , x.peakSoundDb
    , x.blastLocation
    , x.createdBy
    , x.createdDateUtc
    , x.modifiedBy
    , x.modifiedDateUtc
FROM dbo.blastRecord AS x
WHERE x.isDeleted = 0;
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'VIEW'
    , @ObjectName  = N'vwBlastRecord'
    , @Description = N'Active blast records. Soft-delete filter applied; read path over dbo.blastRecord.';
GO
