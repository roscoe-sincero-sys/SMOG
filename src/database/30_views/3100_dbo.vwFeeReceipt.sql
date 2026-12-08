SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.vwFeeReceipt
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Active fee receipts. Read path over dbo.feeReceipt with the soft-delete filter applied in one place.

========================================================================================================================
Requirements and Key Dependencies:

dbo.feeReceipt

========================================================================================================================
Notes:

Soft delete is enforced here; procedures read through this view rather than the base table. Row-level security on the
base table, where one applies, filters this view too.

========================================================================================================================
Example Usage and Performance:

select * from dbo.vwFeeReceipt;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER VIEW dbo.vwFeeReceipt
AS
SELECT
      x.feeReceiptId
    , x.receiptNumber
    , x.receiptTypeCode
    , x.amount
    , x.receivedDate
    , x.receiptStatusCode
    , x.permitId
    , x.licenseId
    , x.notes
    , x.submissionKey
    , x.createdBy
    , x.createdDateUtc
    , x.modifiedBy
    , x.modifiedDateUtc
FROM dbo.feeReceipt AS x
WHERE x.isDeleted = 0;
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'VIEW'
    , @ObjectName  = N'vwFeeReceipt'
    , @Description = N'Active fee receipts. Soft-delete filter applied; read path over dbo.feeReceipt.';
GO
