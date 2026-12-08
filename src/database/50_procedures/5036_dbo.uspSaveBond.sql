SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspSaveBond
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Creates or updates a reclamation bond on a permit.

========================================================================================================================
Requirements and Key Dependencies:

dbo.bond, dbo.permit, auth.udfActorCan

logs.uspStartExecutionLogging, logs.uspRecordExecutionError and logs.ExecutionLog, installed by
00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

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

exec dbo.uspSaveBond ...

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
Description:	Releasing a bond, and changing a bond that already has a decision, now require canApprove.

-----------------------------------------------------------------------------------------------------------------------

Date:		2026-12-05
Author:		SMOG development team
Ticket:		SMOG-RBAC
Description:	Checks the insert permission to create and the update permission to change, instead of edit.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspSaveBond
      @bondId              INT             = NULL
    , @bondNumber          VARCHAR (30)
    , @permitId            INT
    , @bondAmount          DECIMAL (12, 2)
    , @issuedBy            NVARCHAR (200)
    , @bondTypeCode        CHAR (2)
    , @actionTypeCode      VARCHAR (20)
    , @issueDate           DATE
    , @bondStatusCode      VARCHAR (20)    = 'PENDING'
    , @decisionCode        VARCHAR (20)    = 'UNDER REVIEW'
    , @replacementDueDate  DATE            = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 instrumentation. Boilerplate: copied verbatim from templates/procedure.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspSaveBond]')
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
    SET @KeyParameters = CONCAT (N'BondId=', @bondId, N', PermitId=', @permitId, N', Status=', @bondStatusCode, N', Decision=', @decisionCode);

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

        -- requirements/RBAC.txt: creating and changing are separate permissions.
        IF auth.udfActorCan (IIF (@bondId IS NULL, 'financials.insert', 'financials.update')) = 0
        BEGIN
            DECLARE @deniedMessage NVARCHAR (200) = IIF (@bondId IS NULL, N'Your role does not permit creating bonds.', N'Your role does not permit changing bonds.');
            ;THROW 50102, @deniedMessage, 1;
        END;

        IF NOT EXISTS (SELECT 1 FROM dbo.permit WHERE permitId = @permitId AND isDeleted = 0)
        BEGIN
            ;THROW 50100, N'Permit not found.', 1;
        END;

        -- Approving or denying a bond, and releasing one, are MDE decisions; once a bond has a decision its terms are fixed.
        -- An approver may do all of it. Everyone else may enter and correct bonds that are still under review.
        IF auth.udfActorCan ('approve') = 0
        BEGIN
            IF @decisionCode <> 'UNDER REVIEW'
               AND NOT EXISTS (SELECT 1 FROM dbo.bond WHERE bondId = @bondId AND decisionCode = @decisionCode AND isDeleted = 0)
            BEGIN
                ;THROW 50102, N'Bond decisions require an approver role.', 1;
            END;

            IF @bondStatusCode = 'RELEASED'
               AND NOT EXISTS (SELECT 1 FROM dbo.bond WHERE bondId = @bondId AND bondStatusCode = 'RELEASED' AND isDeleted = 0)
            BEGIN
                ;THROW 50102, N'Releasing a bond requires an approver role.', 1;
            END;

            IF EXISTS (SELECT 1
                         FROM dbo.bond AS b
                        WHERE b.bondId       = @bondId
                          AND b.isDeleted    = 0
                          AND b.decisionCode <> 'UNDER REVIEW'
                          AND (   b.bondNumber         IS DISTINCT FROM @bondNumber
                               OR b.permitId           IS DISTINCT FROM @permitId
                               OR b.bondAmount         IS DISTINCT FROM @bondAmount
                               OR b.issuedBy           IS DISTINCT FROM @issuedBy
                               OR b.bondTypeCode       IS DISTINCT FROM @bondTypeCode
                               OR b.actionTypeCode     IS DISTINCT FROM @actionTypeCode
                               OR b.issueDate          IS DISTINCT FROM @issueDate
                               OR b.bondStatusCode     IS DISTINCT FROM @bondStatusCode
                               OR b.decisionCode       IS DISTINCT FROM @decisionCode))
            BEGIN
                ;THROW 50102, N'This bond has a decision recorded. Only an approver can change its terms, status or decision.', 1;
            END;
        END;

        IF @bondId IS NULL
        BEGIN
            INSERT dbo.bond (bondNumber, permitId, bondAmount, issuedBy, bondTypeCode, actionTypeCode, issueDate,
                             bondStatusCode, decisionCode, replacementDueDate)
            VALUES (@bondNumber, @permitId, @bondAmount, @issuedBy, @bondTypeCode, @actionTypeCode, @issueDate,
                    @bondStatusCode, @decisionCode, @replacementDueDate);

            SET @bondId = SCOPE_IDENTITY ();
            SET @Comments = CONCAT (N'Created bond ', @bondId);
        END
        ELSE
        BEGIN
            UPDATE dbo.bond
               SET bondNumber         = @bondNumber
                 , permitId           = @permitId
                 , bondAmount         = @bondAmount
                 , issuedBy           = @issuedBy
                 , bondTypeCode       = @bondTypeCode
                 , actionTypeCode     = @actionTypeCode
                 , issueDate          = @issueDate
                 , bondStatusCode     = @bondStatusCode
                 , decisionCode       = @decisionCode
                 , replacementDueDate = @replacementDueDate
             WHERE bondId    = @bondId
               AND isDeleted = 0;

            IF @@ROWCOUNT = 0
            BEGIN
                ;THROW 50100, N'Bond not found.', 1;
            END;

            SET @Comments = CONCAT (N'Updated bond ', @bondId);
        END;

        SELECT @bondId AS bondId;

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
    , @ObjectName  = N'uspSaveBond'
    , @Description = N'Creates or updates a reclamation bond on a permit.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspSaveBond TO applicationRole;
END;
GO
