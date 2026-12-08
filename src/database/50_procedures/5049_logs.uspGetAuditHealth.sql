SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   logs.uspGetAuditHealth
Author:       SMOG development team
CreateDate:   2026-12-05
========================================================================================================================
Description:

Reports the health of the audit trail per application instance: when each writer last sent a heartbeat, whether it stopped cleanly, how many events are missing from its sequence, how many it reported lost, and how far its clock is from the database server's.

========================================================================================================================
Requirements and Key Dependencies:

logs.userActivity (the instanceId, sequenceNumber and service-event columns added by SMOG-LOG-HARDENING), auth.udfActorCan

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Every application process numbers its events 1, 2, 3 ... as it queues them, writes AUDIT_WRITER_STARTED when it starts,
AUDIT_HEARTBEAT every few minutes, AUDIT_GAP when it had to discard events, and AUDIT_WRITER_STOPPED when it shuts down.
From those:

  writerState  RUNNING              heartbeat within @heartbeatStaleMinutes
               STALE                no heartbeat since then and no later instance on the host: the writer, or the whole
                                    application, has stopped without saying so. Investigate now.
               ENDED_WITHOUT_STOP   a later instance started on the same host without this one stopping cleanly (crash or
                                    forced recycle). Events it had queued but not written are lost; the window is between
                                    lastEventUtc and the next instance's first event.
               STOPPED              clean shutdown.
  missingEvents  sum of the gaps in the instance's sequence. A gap younger than @settleMinutes is not counted, because the
                 writer may still be replaying events it spooled to disk during a database outage.
  maxClockSkewMs largest difference, over the last 24 hours, between a heartbeat's application time and the database
                 time it was recorded at. It includes the network round trip, so a few hundred ms is normal.
                 Heartbeats marked DELAYED_WRITE (spooled during a database outage) are left out.

Callers: the Audit Log page (viewAudit), the application's security-alert job (SESSION_CONTEXT SystemTask =
SECURITY_ALERTS, no user), and an external monitor connecting with a login in readOnlyRole, which is the independent
channel: it still works when the application itself is down.

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

========================================================================================================================
Example Usage and Performance:

exec logs.uspGetAuditHealth;                                   -- last 7 days
exec logs.uspGetAuditHealth @heartbeatStaleMinutes = 10;

One pass over the window's rows, read through IX_logs_userActivity_InstanceId_SequenceNumber.

========================================================================================================================
Modification History:

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-LOG-HARDENING
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-LOG-HARDENING
Description:	maxClockSkewMs leaves out heartbeats marked DELAYED_WRITE, found in the outage test.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE logs.uspGetAuditHealth
      @sinceUtc               DATETIME2 (3) = NULL
    , @heartbeatStaleMinutes  INT           = 15
    , @settleMinutes          INT           = 30
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[logs].[uspGetAuditHealth]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'SinceUtc=', @sinceUtc, N', HeartbeatStaleMinutes=', @heartbeatStaleMinutes, N', SettleMinutes=', @settleMinutes);

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        -- Auditors; the security-alert job (no user, read-only SystemTask key no request path sets); or a monitoring login
        -- in readOnlyRole (or db_owner) that is not the application's own login.
        IF auth.udfActorCan ('viewAudit') = 0
           AND NOT (    SESSION_CONTEXT (N'AppUserId') IS NULL
                    AND CAST (SESSION_CONTEXT (N'SystemTask') AS NVARCHAR (50)) = N'SECURITY_ALERTS')
           AND NOT (    COALESCE (IS_ROLEMEMBER (N'applicationRole'), 0) = 0
                    AND (COALESCE (IS_ROLEMEMBER (N'readOnlyRole'), 0) = 1 OR COALESCE (IS_MEMBER (N'db_owner'), 0) = 1))
        BEGIN
            ;THROW 50102, N'Your role does not permit viewing the audit log.', 1;
        END;

        DECLARE @now DATETIME2 (3) = SYSUTCDATETIME ();
        SET @sinceUtc = COALESCE (@sinceUtc, DATEADD (DAY, -7, @now));

        WITH stream AS (
            SELECT a.instanceId, a.hostName, a.environmentName, a.eventType, a.occurredUtc, a.createdDateUtc, a.sequenceNumber
                 , a.resultCount, a.reasonCode
                 , a.sequenceNumber - LAG (a.sequenceNumber) OVER (PARTITION BY a.instanceId ORDER BY a.sequenceNumber) - 1 AS missingBefore
              FROM logs.userActivity AS a
             WHERE a.isDeleted   = 0
               AND a.instanceId  IS NOT NULL
               AND a.occurredUtc >= @sinceUtc
        ),
        perInstance AS (
            SELECT s.instanceId
                 , MAX (s.hostName)                                                                   AS hostName
                 , MAX (s.environmentName)                                                            AS environmentName
                 , MIN (s.occurredUtc)                                                                AS firstEventUtc
                 , MAX (s.occurredUtc)                                                                AS lastEventUtc
                 , MAX (CASE WHEN s.eventType = 'AUDIT_HEARTBEAT' THEN s.occurredUtc END)             AS lastHeartbeatUtc
                 , MAX (CASE WHEN s.eventType = 'AUDIT_WRITER_STOPPED' THEN s.occurredUtc END)        AS stoppedUtc
                 , MAX (s.sequenceNumber)                                                             AS lastSequenceNumber
                 , COUNT (*)                                                                          AS recordedEvents
                 , SUM (CASE WHEN s.missingBefore > 0 AND s.occurredUtc < DATEADD (MINUTE, -@settleMinutes, @now)
                             THEN 1 ELSE 0 END)                                                       AS sequenceGaps
                 , SUM (CASE WHEN s.missingBefore > 0 AND s.occurredUtc < DATEADD (MINUTE, -@settleMinutes, @now)
                             THEN s.missingBefore ELSE 0 END)                                         AS missingEvents
                 , SUM (CASE WHEN s.eventType = 'AUDIT_GAP' THEN COALESCE (s.resultCount, 0) ELSE 0 END) AS reportedLostEvents
                 , MAX (CASE WHEN s.eventType = 'AUDIT_HEARTBEAT' AND s.occurredUtc >= DATEADD (HOUR, -24, @now)
                              AND s.reasonCode IS NULL   -- DELAYED_WRITE: spooled during an outage, written late
                             THEN ABS (DATEDIFF_BIG (MILLISECOND, s.occurredUtc, s.createdDateUtc)) END) AS maxClockSkewMs
              FROM stream AS s
             GROUP BY s.instanceId
        )
        SELECT p.instanceId
             , p.hostName
             , p.environmentName
             , p.firstEventUtc
             , p.lastEventUtc
             , p.lastHeartbeatUtc
             , DATEDIFF (MINUTE, COALESCE (p.lastHeartbeatUtc, p.firstEventUtc), @now) AS minutesSinceHeartbeat
             , p.lastSequenceNumber
             , p.recordedEvents
             , p.sequenceGaps
             , p.missingEvents
             , p.reportedLostEvents
             , CAST (p.maxClockSkewMs AS INT) AS maxClockSkewMs
             , CASE WHEN p.stoppedUtc IS NOT NULL THEN 'STOPPED'
                    WHEN EXISTS (SELECT 1
                                   FROM perInstance AS n
                                  WHERE n.hostName IS NOT DISTINCT FROM p.hostName
                                    AND n.instanceId <> p.instanceId
                                    AND n.firstEventUtc > p.lastEventUtc) THEN 'ENDED_WITHOUT_STOP'
                    WHEN DATEDIFF (MINUTE, COALESCE (p.lastHeartbeatUtc, p.firstEventUtc), @now) > @heartbeatStaleMinutes THEN 'STALE'
                    ELSE 'RUNNING'
               END AS writerState
          FROM perInstance AS p
         ORDER BY p.lastEventUtc DESC;

        -- =========================================================================================
        -- ===== End of the procedure's own work. ===================================================
        -- =========================================================================================

    END TRY
    BEGIN CATCH

        SELECT @ErrorNumber = ERROR_NUMBER ()
             , @ErrorProc   = ERROR_PROCEDURE ()
             , @ErrorLine   = ERROR_LINE ()
             , @ErrorMsg    = ERROR_MESSAGE ()
                            + N' (error '  + CAST (ERROR_NUMBER () AS NVARCHAR (11))
                            + N', line '   + CAST (ERROR_LINE ()   AS NVARCHAR (11)) + N')';

        EXEC logs.uspRecordExecutionError
              @ProcedureName   = @ProcName
            , @KeyParameters   = @KeyParameters
            , @ExecutionLogId  = NULL
            , @ErrorMessage    = @ErrorMsg
            , @ErrorProcedure  = @ErrorProc
            , @ErrorNumber     = @ErrorNumber
            , @ErrorLine       = @ErrorLine
            , @DynamicSql      = @DynamicSql
            , @ContextMessage  = @ContextMessage;

        ;THROW;

    END CATCH;

    RETURN 0;
END;
GO

EXEC util.uspSetObjectDescription
      @SchemaName  = N'logs'
    , @ObjectType  = N'PROCEDURE'
    , @ObjectName  = N'uspGetAuditHealth'
    , @Description = N'Reports the health of the audit trail per application instance: when each writer last sent a heartbeat, whether it stopped cleanly, how many events are missing from its sequence, how many it reported lost, and how far its clock is from the database server''s.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON logs.uspGetAuditHealth TO applicationRole;
END;
GO

IF DATABASE_PRINCIPAL_ID (N'readOnlyRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON logs.uspGetAuditHealth TO readOnlyRole;
END;
GO
