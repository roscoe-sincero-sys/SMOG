SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.vwLicense
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Active licenses. Excludes the encrypted SSN column. Read path over dbo.license with the soft-delete filter applied in one place.

========================================================================================================================
Requirements and Key Dependencies:

dbo.license

========================================================================================================================
Notes:

Soft delete is enforced here; procedures read through this view rather than the base table. Row-level security on the
base table, where one applies, filters this view too.

========================================================================================================================
Example Usage and Performance:

select * from dbo.vwLicense;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER VIEW dbo.vwLicense
AS
SELECT
      x.licenseId
    , x.licenseNumber
    , x.companyName
    , x.controlNumber
    , x.licenseeSsnLast4
    , x.federalTaxId
    , x.licenseStatusId
    , x.applicationDate
    , x.lastActionDate
    , x.submissionKey
    , x.createdBy
    , x.createdDateUtc
    , x.modifiedBy
    , x.modifiedDateUtc
    , x.expirationDate
    , x.isPaused
    , x.applicationTypeCode
    , x.sourceLicenseId
    , x.rootLicenseId
    , x.replacedByLicenseId
    , x.actualEndDate
FROM dbo.license AS x
WHERE x.isDeleted = 0;
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'VIEW'
    , @ObjectName  = N'vwLicense'
    , @Description = N'Active licenses. Excludes the encrypted SSN column. Soft-delete filter applied; read path over dbo.license.';
GO
