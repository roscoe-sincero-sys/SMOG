/*
    Corrects permit terms that already have an issued successor. Run by deploy.ps1 as a maintenance connection
    after the permit status catalog is seeded. Each status correction appends to the workflow history.
*/
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

DECLARE @expiredStatusId INT = (SELECT permitStatusId FROM dbo.permitStatus WHERE statusCode = 'EXPIRED' AND isDeleted = 0);
DECLARE @supersededStatusId INT = (SELECT permitStatusId FROM dbo.permitStatus WHERE statusCode = 'REPLACED' AND isDeleted = 0);
IF @expiredStatusId IS NULL OR @supersededStatusId IS NULL
BEGIN
    ;THROW 50000, N'Seed the permit status catalog before correcting superseded terms.', 1;
END;

BEGIN TRANSACTION;

DECLARE @renewedTerms TABLE (permitId INT PRIMARY KEY);

-- The reciprocal lineage link is written only on issuance and survives later changes to the successor.
UPDATE predecessor
   SET permitStatusId = @supersededStatusId
OUTPUT inserted.permitId INTO @renewedTerms (permitId)
  FROM dbo.permit AS predecessor
  JOIN dbo.permit AS successor ON successor.permitId = predecessor.replacedByPermitId
                             AND successor.sourcePermitId = predecessor.permitId
 WHERE predecessor.isDeleted = 0 AND predecessor.permitStatusId = @expiredStatusId
   AND successor.applicationTypeCode = 'RENEWAL';

INSERT dbo.workflowEvent (entityType, entityId, fromStatusCode, toStatusCode, actionCode, comment)
SELECT 'PERMIT', permitId, 'EXPIRED', 'REPLACED', 'SUPERSEDE', N'Status corrected because a renewal was issued.'
  FROM @renewedTerms;

UPDATE predecessor
   SET actualEndDate = dates.issueDate
  FROM dbo.permit AS predecessor
  JOIN dbo.permit AS successor ON successor.permitId = predecessor.replacedByPermitId
                             AND successor.sourcePermitId = predecessor.permitId
 OUTER APPLY (SELECT TOP (1) e.occurredUtc FROM dbo.workflowEvent AS e
               WHERE e.entityType = 'PERMIT' AND e.entityId = successor.permitId AND e.isDeleted = 0
                 AND e.actionCode = 'STEP' AND e.toStatusCode = 'ISS'
               ORDER BY e.occurredUtc, e.workflowEventId) AS issue
 CROSS APPLY (VALUES (COALESCE (CAST (issue.occurredUtc AT TIME ZONE 'UTC' AT TIME ZONE 'Eastern Standard Time' AS DATE),
                                successor.effectiveDate))) AS dates (issueDate)
 WHERE predecessor.isDeleted = 0 AND predecessor.permitStatusId = @supersededStatusId
   AND successor.applicationTypeCode = 'MODIFICATION'
   AND dates.issueDate IS NOT NULL AND predecessor.actualEndDate IS DISTINCT FROM dates.issueDate;

COMMIT TRANSACTION;
GO
