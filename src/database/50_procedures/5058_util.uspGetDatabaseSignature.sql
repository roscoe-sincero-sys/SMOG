SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/*
ObjectName:   util.uspGetDatabaseSignature
Author:       SMOG development team
CreateDate:   2026-12-06
Description:  Returns the current signature. No DDL details are exposed to the sign-in screen.
Modification History:
    2026-12-06  Initial version.
*/
CREATE OR ALTER PROCEDURE util.uspGetDatabaseSignature
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        SELECT TOP (1) dbSignature
          FROM util.databaseSignature
         WHERE isDeleted = 0
         ORDER BY databaseSignatureId DESC;
    END TRY
    BEGIN CATCH
        DECLARE @errorMessage NVARCHAR (MAX) = ERROR_MESSAGE (),
                @errorNumber INT = ERROR_NUMBER (), @errorLine INT = ERROR_LINE ();
        EXEC logs.uspRecordExecutionError
              @ProcedureName = N'[util].[uspGetDatabaseSignature]'
            , @ExecutionLogId = NULL
            , @ErrorMessage = @errorMessage
            , @ErrorNumber = @errorNumber
            , @ErrorLine = @errorLine;
        ;THROW;
    END CATCH;
END;
GO

EXEC util.uspSetObjectDescription
      @SchemaName = N'util'
    , @ObjectType = N'PROCEDURE'
    , @ObjectName = N'uspGetDatabaseSignature'
    , @Description = N'Reads the active database signature for a configuration comparison.';
GO

GRANT EXECUTE ON util.uspGetDatabaseSignature TO applicationRole;
GO
