SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.vwPermit
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Active permits. Excludes the encrypted SSN column. Row-level security applies through the base table. Read path over dbo.permit with the soft-delete filter applied in one place.

========================================================================================================================
Requirements and Key Dependencies:

dbo.permit

========================================================================================================================
Notes:

Soft delete is enforced here; procedures read through this view rather than the base table. Row-level security on the
base table, where one applies, filters this view too.

========================================================================================================================
Example Usage and Performance:

select * from dbo.vwPermit;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER VIEW dbo.vwPermit
AS
SELECT
      x.permitId
    , x.permitNumber
    , x.commonName
    , x.permitTypeCode
    , x.licenseId
    , x.countyId
    , x.permitStatusId
    , x.reviewerAppUserId
    , x.acreage
    , x.npdesNumber
    , x.sicCode
    , x.effectiveDate
    , x.expirationDate
    , x.latitude
    , x.longitude
    , x.ownerFirstName
    , x.ownerLastName
    , x.ownerSsnLast4
    , x.federalTaxId
    , x.wetlandAcres
    , x.blastingRequired
    , x.reforestationRequired
    , x.bondRatePerAcre
    , x.submissionKey
    , x.createdBy
    , x.createdDateUtc
    , x.modifiedBy
    , x.modifiedDateUtc
    , x.isPaused
    , x.applicationReceivedDate
    , x.applicationTypeCode
    , x.sourcePermitId
    , x.rootPermitId
    , x.replacedByPermitId
    , x.actualEndDate
    , x.transferConsentConfirmed
FROM dbo.permit AS x
WHERE x.isDeleted = 0;
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'VIEW'
    , @ObjectName  = N'vwPermit'
    , @Description = N'Active permits. Excludes the encrypted SSN column. Row-level security applies through the base table. Soft-delete filter applied; read path over dbo.permit.';
GO
