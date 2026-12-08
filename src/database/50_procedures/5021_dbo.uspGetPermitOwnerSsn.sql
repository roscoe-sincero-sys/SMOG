SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspGetPermitOwnerSsn
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Returns the encrypted owner SSN of one permit for an authorized reveal, recording the disclosure.

========================================================================================================================
Requirements and Key Dependencies:

dbo.permit (base table: the view omits the cipher column), logs.piiDisclosure, auth.udfActorCan

logs.uspStartExecutionLogging, logs.uspRecordExecutionError and logs.ExecutionLog, installed by
00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Each disclosure is written to logs.piiDisclosure in the same transaction that returns the value, so the record of who
saw it cannot be lost. Limits: @maxPerHour and @maxPerDay disclosures per user (error 50104 when reached).

Fully instrumented (rule 8): a logs.ExecutionLog row is opened before the transaction and closed after the commit, the
row is re-created in the CATCH if a caller's rollback destroyed it, and a bare ;THROW; re-raises the original error
number. The boilerplate is copied from templates/procedure.sql; only the parameters, @KeyParameters, the work between
the ===== banners and @Comments differ.

Errors this procedure raises itself use THROW with a number the application branches on:
50100 = record not found or not visible to the caller (row-level security), 50101 = the record changed since it was
read, 50102 = the caller's role does not permit the action, 50103 = business rule rejected the request.

The acting user is SESSION_CONTEXT (N'AppUserId'), set read-only by the web application on every connection.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspGetPermitOwnerSsn ...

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
Description:	Now a write procedure: records each disclosure in logs.piiDisclosure and enforces a per-user quota (50104).

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspGetPermitOwnerSsn
      @permitId    INT
    , @maxPerHour  INT = 20
    , @maxPerDay   INT = 60
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 instrumentation. Boilerplate: copied verbatim from templates/procedure.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspGetPermitOwnerSsn]')
          , @StartTimeUtc   DATETIME2 (3)  = SYSUTCDATETIME ()
          , @EndTimeUtc     DATETIME2 (3)  = NULL
          , @ExecutionId    BIGINT         = NULL
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @Comments       NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = CONCAT (N'PermitId=', @permitId);

    BEGIN TRY

        EXEC logs.uspStartExecutionLogging
              @ProcedureName          = @ProcName
            , @KeyParameters          = @KeyParameters
            , @StartDateUtc           = @StartTimeUtc
            , @ReCreatedAfterRollback = 0
            , @ExecutionLogId         = @ExecutionId OUTPUT;

        BEGIN TRANSACTION;

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        IF auth.udfActorCan ('revealPii') = 0
        BEGIN
            ;THROW 50102, N'Your role does not permit revealing sensitive data.', 1;
        END;

        DECLARE @actorId INT           = TRY_CAST (SESSION_CONTEXT (N'AppUserId') AS INT)
              , @now     DATETIME2 (3) = SYSUTCDATETIME ()
              , @cipher  VARBINARY (256)
              , @found   BIT           = 0;

        -- Per-user quota, counted in the database so it holds across every application instance.
        IF (SELECT COUNT (*) FROM logs.piiDisclosure
             WHERE appUserId = @actorId AND disclosedUtc >= DATEADD (HOUR, -1, @now) AND isDeleted = 0) >= @maxPerHour
           OR (SELECT COUNT (*) FROM logs.piiDisclosure
                WHERE appUserId = @actorId AND disclosedUtc >= DATEADD (DAY, -1, @now) AND isDeleted = 0) >= @maxPerDay
        BEGIN
            ;THROW 50104, N'You have reached the limit for revealing Social Security numbers. Try again later, or ask an administrator if your work needs more.', 1;
        END;

        -- Row-level security applies: a record outside the caller's counties is not found.
        SELECT @cipher = x.ownerSsnCipher
             , @found  = 1
          FROM dbo.permit AS x
         WHERE x.permitId = @permitId
           AND x.isDeleted = 0;

        IF @found = 0
        BEGIN
            ;THROW 50100, N'Permit not found.', 1;
        END;

        IF @cipher IS NOT NULL
        BEGIN
            INSERT logs.piiDisclosure (appUserId, entityType, entityId, disclosedUtc)
            VALUES (@actorId, 'PERMIT', @permitId, @now);
        END;

        SET @Comments = IIF (@cipher IS NULL, N'No SSN on file.', N'SSN disclosed.');

        SELECT @cipher AS ownerSsnCipher;

        -- =========================================================================================
        -- ===== End of the procedure's own work. ===================================================
        -- =========================================================================================

        IF @@TRANCOUNT > 0
        BEGIN
            COMMIT TRANSACTION;
        END;

        SET @EndTimeUtc = SYSUTCDATETIME ();

        IF @ExecutionId IS NOT NULL
        BEGIN
            UPDATE logs.ExecutionLog
               SET EndDateUtc           = @EndTimeUtc
                 , ElapsedMilliseconds  = CAST (LEAST (DATEDIFF_BIG (MILLISECOND, @StartTimeUtc, @EndTimeUtc)
                                                     , CAST (2147483647 AS BIGINT)) AS INT)
                 , Successful           = 1
                 , Comments             = @Comments
                 , modifiedBy      = ORIGINAL_LOGIN ()
                 , modifiedDateUtc = @EndTimeUtc
             WHERE ExecutionLogId = @ExecutionId;
        END;

    END TRY
    BEGIN CATCH

        SELECT @ErrorNumber = ERROR_NUMBER ()
             , @ErrorProc   = ERROR_PROCEDURE ()
             , @ErrorLine   = ERROR_LINE ()
             , @ErrorMsg    = ERROR_MESSAGE ()
                            + N' (error '  + CAST (ERROR_NUMBER () AS NVARCHAR (11))
                            + N', line '   + CAST (ERROR_LINE ()   AS NVARCHAR (11)) + N')';

        IF XACT_STATE () <> 0
        BEGIN
            ROLLBACK TRANSACTION;
        END;

        BEGIN TRY
            IF @ExecutionId IS NULL
               OR NOT EXISTS (SELECT 1
                                FROM logs.ExecutionLog
                               WHERE ExecutionLogId = @ExecutionId)
            BEGIN
                EXEC logs.uspStartExecutionLogging
                      @ProcedureName          = @ProcName
                    , @KeyParameters          = @KeyParameters
                    , @StartDateUtc           = @StartTimeUtc
                    , @ReCreatedAfterRollback = 1
                    , @ExecutionLogId         = @ExecutionId OUTPUT;
            END;
        END TRY
        BEGIN CATCH
            SET @ExecutionId = NULL;
        END CATCH;

        EXEC logs.uspRecordExecutionError
              @ProcedureName   = @ProcName
            , @KeyParameters   = @KeyParameters
            , @ExecutionLogId  = @ExecutionId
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
      @SchemaName  = N'dbo'
    , @ObjectType  = N'PROCEDURE'
    , @ObjectName  = N'uspGetPermitOwnerSsn'
    , @Description = N'Returns the encrypted owner SSN of one permit for an authorized reveal, recording the disclosure.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspGetPermitOwnerSsn TO applicationRole;
END;
GO
