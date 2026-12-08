SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   logs.uspGetUnusualActivity
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Flags patterns in the user activity audit trail that deserve review: repeated failed sign-ins, lockouts, one user signing in from several IP addresses, off-hours activity, heavy record access, repeated PII reveals and access denials.

========================================================================================================================
Requirements and Key Dependencies:

logs.userActivity, auth.udfActorCan

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Thresholds are parameters so the audit page can tune them. AT TIME ZONE 'Eastern Standard Time' handles daylight saving.
Also called by the application's security-alert job, which e-mails new high-severity findings.

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec logs.uspGetUnusualActivity;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-SEC-REVIEW
Description:	Added DISTRIBUTED_FAILED_SIGN_INS, PASSWORD_SPRAYING, SIGN_IN_FAILURE_SPIKE, RATE_LIMITED and
PRIVILEGE_CHANGE_THEN_SENSITIVE_READS. Callable by the security-alert job (SESSION_CONTEXT SystemTask = SECURITY_ALERTS, no user); added the
USER_ADMINISTRATION finding.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC
Description:	USER_ADMINISTRATION includes role changes (ROLE_ADMIN); added RECORD_DELETIONS (@deleteThreshold or more
				soft deletes by one user: medium; twice that: high).

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE logs.uspGetUnusualActivity
      @sinceUtc               DATETIME2 (3) = NULL
    , @failedLoginThreshold   INT           = 5
    , @recordViewThreshold    INT           = 200
    , @piiRevealThreshold     INT           = 10
    , @businessDayStartHour   INT           = 6
    , @businessDayEndHour     INT           = 20
    , @deleteThreshold        INT           = 5
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[logs].[uspGetUnusualActivity]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'SinceUtc=', @sinceUtc, N', FailedLoginThreshold=', @failedLoginThreshold, N', RecordViewThreshold=', @recordViewThreshold, N', PiiRevealThreshold=', @piiRevealThreshold);

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        -- Auditors, and the application's security-alert job. The job runs with no signed-in user and identifies itself
        -- with a read-only SESSION_CONTEXT key that no request path sets.
        IF auth.udfActorCan ('viewAudit') = 0
           AND NOT (    SESSION_CONTEXT (N'AppUserId') IS NULL
                    AND CAST (SESSION_CONTEXT (N'SystemTask') AS NVARCHAR (50)) = N'SECURITY_ALERTS')
        BEGIN
            ;THROW 50102, N'Your role does not permit viewing the audit log.', 1;
        END;

        SET @sinceUtc = COALESCE (@sinceUtc, DATEADD (DAY, -7, SYSUTCDATETIME ()));

        WITH recent AS (
            SELECT a.*
                 -- Business hours are judged in Maryland local time.
                 , DATEPART (HOUR, CAST (a.occurredUtc AS DATETIMEOFFSET (3)) AT TIME ZONE 'Eastern Standard Time') AS localHour
              FROM logs.userActivity AS a
             WHERE a.isDeleted = 0 AND a.occurredUtc >= @sinceUtc
        )
        SELECT f.findingType, f.severity, f.userName, f.ipAddress, f.eventCount, f.firstUtc, f.lastUtc, f.detail
          FROM (
                SELECT 'FAILED_SIGN_INS' AS findingType, 'high' AS severity, userName, ipAddress
                     , COUNT (*) AS eventCount, MIN (occurredUtc) AS firstUtc, MAX (occurredUtc) AS lastUtc
                     , N'Repeated failed password or one-time-code attempts' AS detail
                  FROM recent
                 WHERE eventType IN ('LOGIN_PASSWORD_FAILED', 'OTP_FAILED')
                 GROUP BY userName, ipAddress
                HAVING COUNT (*) >= @failedLoginThreshold
                UNION ALL
                -- One account attacked from several addresses: each address stays under the per-address threshold.
                SELECT 'DISTRIBUTED_FAILED_SIGN_INS', 'high', userName, NULL, COUNT (*), MIN (occurredUtc), MAX (occurredUtc)
                     , CONCAT (N'Failed sign-ins for one account from ', COUNT (DISTINCT ipAddress), N' different IP addresses')
                  FROM recent
                 WHERE eventType IN ('LOGIN_PASSWORD_FAILED', 'OTP_FAILED')
                 GROUP BY userName
                HAVING COUNT (*) >= @failedLoginThreshold AND COUNT (DISTINCT ipAddress) >= 3
                UNION ALL
                -- Password spraying: one address trying many accounts.
                SELECT 'PASSWORD_SPRAYING', 'high', NULL, ipAddress, COUNT (*), MIN (occurredUtc), MAX (occurredUtc)
                     , CONCAT (N'Failed sign-ins against ', COUNT (DISTINCT userName), N' different user names from one IP address')
                  FROM recent
                 WHERE eventType = 'LOGIN_PASSWORD_FAILED'
                 GROUP BY ipAddress
                HAVING COUNT (DISTINCT userName) >= 5
                UNION ALL
                -- Spraying spread across addresses: many accounts failing in the window, whatever the source.
                SELECT 'SIGN_IN_FAILURE_SPIKE', 'high', NULL, NULL, COUNT (*), MIN (occurredUtc), MAX (occurredUtc)
                     , CONCAT (N'Failed sign-ins against ', COUNT (DISTINCT userName), N' user names from ', COUNT (DISTINCT ipAddress), N' IP addresses')
                  FROM recent
                 WHERE eventType = 'LOGIN_PASSWORD_FAILED'
                HAVING COUNT (DISTINCT userName) >= 20
                UNION ALL
                SELECT 'RATE_LIMITED', 'high', userName, ipAddress, COUNT (*), MIN (occurredUtc), MAX (occurredUtc)
                     , N'Requests refused by a rate limit or quota (automated or bulk access)'
                  FROM recent
                 WHERE eventType = 'RATE_LIMITED'
                 GROUP BY userName, ipAddress
                HAVING COUNT (*) >= 3
                UNION ALL
                -- A privilege grant followed by sensitive reads by the same account.
                SELECT 'PRIVILEGE_CHANGE_THEN_SENSITIVE_READS', 'high', b.userName, NULL, COUNT (*), MIN (b.occurredUtc), MAX (b.occurredUtc)
                     , N'SSN reveals or bulk reads within 24 hours after the account''s access was changed'
                  FROM recent AS a
                  JOIN recent AS b
                    ON b.appUserId = TRY_CAST (a.entityKey AS INT)
                   AND b.occurredUtc BETWEEN a.occurredUtc AND DATEADD (HOUR, 24, a.occurredUtc)
                 WHERE a.eventType = 'USER_ADMIN' AND a.outcome = 'SUCCESS' AND a.entityType = 'USER'
                   AND b.eventType IN ('PII_REVEAL', 'API_REQUEST', 'PAGE_VIEW')
                 GROUP BY b.userName
                HAVING SUM (CASE WHEN b.eventType = 'PII_REVEAL' THEN 1 ELSE 0 END) >= 1
                    OR COUNT (*) >= @recordViewThreshold / 2
                UNION ALL
                SELECT 'ACCOUNT_LOCKED', 'high', userName, NULL, COUNT (*), MIN (occurredUtc), MAX (occurredUtc)
                     , N'Account locked after too many failed attempts'
                  FROM recent WHERE eventType = 'LOGIN_LOCKED_OUT'
                 GROUP BY userName
                UNION ALL
                SELECT 'MULTIPLE_IP_ADDRESSES', 'medium', userName, NULL, COUNT (DISTINCT ipAddress), MIN (occurredUtc), MAX (occurredUtc)
                     , CONCAT (N'Signed in from ', COUNT (DISTINCT ipAddress), N' different IP addresses')
                  FROM recent WHERE eventType = 'OTP_VERIFIED'
                 GROUP BY userName
                HAVING COUNT (DISTINCT ipAddress) > 2
                UNION ALL
                SELECT 'OFF_HOURS_ACTIVITY', 'medium', userName, NULL, COUNT (*), MIN (occurredUtc), MAX (occurredUtc)
                     , CONCAT (N'Activity outside ', @businessDayStartHour, N':00-', @businessDayEndHour, N':00 Eastern')
                  FROM recent
                 WHERE appUserId IS NOT NULL AND (localHour < @businessDayStartHour OR localHour >= @businessDayEndHour)
                 GROUP BY userName
                UNION ALL
                SELECT 'HEAVY_RECORD_ACCESS', 'medium', userName, NULL, COUNT (*), MIN (occurredUtc), MAX (occurredUtc)
                     , N'Unusually many record views or API reads in one day (possible bulk extraction)'
                  FROM recent
                 WHERE eventType IN ('PAGE_VIEW', 'API_REQUEST') AND appUserId IS NOT NULL
                 GROUP BY userName, CAST (occurredUtc AS DATE)
                HAVING COUNT (*) >= @recordViewThreshold
                UNION ALL
                SELECT 'PII_REVEALS', 'high', userName, NULL, COUNT (*), MIN (occurredUtc), MAX (occurredUtc)
                     , N'Frequent reveals of full Social Security numbers'
                  FROM recent WHERE eventType = 'PII_REVEAL'
                 GROUP BY userName
                HAVING COUNT (*) >= @piiRevealThreshold
                UNION ALL
                SELECT 'USER_ADMINISTRATION', 'high', userName, NULL, COUNT (*), MIN (occurredUtc), MAX (occurredUtc)
                     , N'Accounts created or changed, roles assigned, roles created, changed or deleted, or passwords reset'
                  FROM recent
                 WHERE eventType IN ('USER_ADMIN', 'ROLE_ADMIN') AND outcome = 'SUCCESS'
                 GROUP BY userName
                UNION ALL
                -- Records deleted in bulk: one user soft-deleting many records in the window.
                SELECT 'RECORD_DELETIONS', IIF (COUNT (*) >= @deleteThreshold * 2, 'high', 'medium'), userName, NULL, COUNT (*)
                     , MIN (occurredUtc), MAX (occurredUtc)
                     , CONCAT (N'Soft-deleted ', COUNT (*), N' record(s)')
                  FROM recent
                 WHERE eventType = 'DELETE' AND outcome = 'SUCCESS'
                 GROUP BY userName
                HAVING COUNT (*) >= @deleteThreshold
                UNION ALL
                SELECT 'ACCESS_DENIED', 'medium', userName, NULL, COUNT (*), MIN (occurredUtc), MAX (occurredUtc)
                     , N'Requests refused for lack of permission or row-level access'
                  FROM recent WHERE outcome = 'DENIED'
                 GROUP BY userName
                HAVING COUNT (*) >= 3
               ) AS f
         ORDER BY CASE f.severity WHEN 'high' THEN 1 ELSE 2 END, f.lastUtc DESC;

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
    , @ObjectName  = N'uspGetUnusualActivity'
    , @Description = N'Flags patterns in the user activity audit trail that deserve review: repeated failed sign-ins, lockouts, one user signing in from several IP addresses, off-hours activity, heavy record access, repeated PII reveals and access denials.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON logs.uspGetUnusualActivity TO applicationRole;
END;
GO
