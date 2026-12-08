/*
    Identifier counters catch up with existing numbers.

    dbo.identifierSequence issues permit, license, receipt and notice-of-violation numbers. A number that entered the
    database some other way (migrated from the legacy system, typed into the receipt form, loaded by the development
    seeder before the procedures moved the counter themselves) could later be issued again by the counter. The insert then
    fails on the unique index and rolls back the draw, so every later attempt fails the same way.

    This script raises each counter to the highest number already in use for its key. Run by deploy.ps1 as db_owner with
    no AppUserId in session context, so row-level security does not hide any rows. Re-runnable and converging: a counter
    only ever moves up, and only when it is behind. Rows are never deleted.
*/
SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

DECLARE @inUse TABLE (sequenceKey VARCHAR (20) PRIMARY KEY, highest INT NOT NULL);

INSERT @inUse (sequenceKey, highest)
SELECT k.sequenceKey, MAX (k.value)
  FROM (
        -- Permits: 27-SP-0001 is counter SP-27.
        SELECT CONCAT (SUBSTRING (permitNumber, 4, 2), '-', LEFT (permitNumber, 2)) AS sequenceKey
             , TRY_CAST (RIGHT (permitNumber, 4) AS INT)                          AS value
          FROM dbo.permit
         WHERE permitNumber LIKE '[0-9][0-9]-[SG][PO]-[0-9][0-9][0-9][0-9]'
        UNION ALL
        -- Licenses: SL-0863 is counter SL.
        SELECT 'SL', TRY_CAST (RIGHT (licenseNumber, 4) AS INT)
          FROM dbo.license
         WHERE licenseNumber LIKE 'SL-[0-9][0-9][0-9][0-9]'
        UNION ALL
        -- Receipts: RCPT-2026-0001 is counter RCPT-2026.
        SELECT LEFT (receiptNumber, 9), TRY_CAST (RIGHT (receiptNumber, 4) AS INT)
          FROM dbo.feeReceipt
         WHERE receiptNumber LIKE 'RCPT-[0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9]'
        UNION ALL
        -- Notices of violation: NV-MP-26-001 is counter NV-MP-26.
        SELECT LEFT (violationNumber, 8), TRY_CAST (RIGHT (violationNumber, 3) AS INT)
          FROM dbo.violation
         WHERE violationNumber LIKE 'NV-MP-[0-9][0-9]-[0-9][0-9][0-9]'
       ) AS k
 GROUP BY k.sequenceKey;

MERGE dbo.identifierSequence AS t
USING @inUse AS s
   ON t.sequenceKey = s.sequenceKey AND t.isDeleted = 0
WHEN MATCHED AND t.lastValue < s.highest THEN
    UPDATE SET lastValue = s.highest
WHEN NOT MATCHED BY TARGET THEN
    INSERT (sequenceKey, lastValue) VALUES (s.sequenceKey, s.highest);
GO
