SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.vwWorkflowEvent
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Active workflow events. Read path over dbo.workflowEvent with the soft-delete filter applied in one place.

========================================================================================================================
Requirements and Key Dependencies:

dbo.workflowEvent

========================================================================================================================
Notes:

Soft delete is enforced here; procedures read through this view rather than the base table. Row-level security on the
base table, where one applies, filters this view too.

========================================================================================================================
Example Usage and Performance:

select * from dbo.vwWorkflowEvent;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER VIEW dbo.vwWorkflowEvent
AS
SELECT
      x.workflowEventId
    , x.entityType
    , x.entityId
    , x.fromStatusCode
    , x.toStatusCode
    , x.actorAppUserId
    , x.comment
    , x.occurredUtc
    , x.createdBy
    , x.createdDateUtc
    , x.modifiedBy
    , x.modifiedDateUtc
    , x.actionCode
FROM dbo.workflowEvent AS x
WHERE x.isDeleted = 0;
GO

DENY SELECT ON dbo.vwWorkflowEvent TO applicationRole;
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'dbo'
    , @ObjectType  = N'VIEW'
    , @ObjectName  = N'vwWorkflowEvent'
    , @Description = N'Active workflow events. Soft-delete filter applied; read path over dbo.workflowEvent.';
GO
