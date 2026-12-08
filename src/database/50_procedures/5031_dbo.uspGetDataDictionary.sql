SET XACT_ABORT ON;
SET QUOTED_IDENTIFIER ON;
GO

/***********************************************************************************************************************
ObjectName:   dbo.uspGetDataDictionary
Author:       SMOG development team
CreateDate:   2026-12-04
========================================================================================================================
Description:

Tables and columns of the dbo schema with their MS_Description text, for the in-application data dictionary.

========================================================================================================================
Requirements and Key Dependencies:

sys.tables, sys.columns, sys.extended_properties

logs.uspRecordExecutionError, installed by 00_foundation/0040_logExecutionLogging.sql.

========================================================================================================================
Notes:

Catalog visibility follows the caller's permissions; the application role holds SELECT on SCHEMA::dbo, so dbo tables are
visible and auth tables are not.

Error-only instrumented read (rule 8): no start row, no completion UPDATE, no transaction. Failures are recorded from
the CATCH with @ExecutionLogId = NULL and re-raised with a bare ;THROW;. Copied from templates/procedure-readonly.sql.

Row-level security on the base tables filters what the caller can see; the acting user is SESSION_CONTEXT (N'AppUserId').
Free-text search terms are never written to @KeyParameters; only their length is.

========================================================================================================================
Example Usage and Performance:

exec dbo.uspGetDataDictionary;

========================================================================================================================
Modification History:

Date:		2026-12-04
Author:		SMOG development team
Ticket:		SMOG-INITIAL
Description:	Initial version.

-----------------------------------------------------------------------------------------------------------------------

***********************************************************************************************************************/
CREATE OR ALTER PROCEDURE dbo.uspGetDataDictionary
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- =============================================================================================
    -- Rule 8 error-only instrumentation. Boilerplate: copied verbatim from templates/procedure-readonly.sql.
    -- =============================================================================================
    DECLARE @ProcName       NVARCHAR (300) = COALESCE (QUOTENAME (OBJECT_SCHEMA_NAME (@@PROCID))
                                                     + N'.' + QUOTENAME (OBJECT_NAME (@@PROCID))
                                                    , N'[dbo].[uspGetDataDictionary]')
          , @KeyParameters  NVARCHAR (MAX) = NULL
          , @ContextMessage NVARCHAR (MAX) = NULL
          , @DynamicSql     NVARCHAR (MAX) = NULL
          , @ErrorMsg       NVARCHAR (MAX) = NULL
          , @ErrorProc      NVARCHAR (300) = NULL
          , @ErrorNumber    INT            = NULL
          , @ErrorLine      INT            = NULL;

    -- Identifiers and counts ONLY.
    SET @KeyParameters = N'(none)';

    SET @ContextMessage = N'Error-only instrumented read: no start row is opened, so @ExecutionLogId is NULL by design.';

    BEGIN TRY

        -- =========================================================================================
        -- ===== The procedure's own work starts here. Everything above and below is boilerplate. ==
        -- =========================================================================================

        SELECT s.name AS schemaName
             , t.name AS tableName
             , CAST (tp.value AS NVARCHAR (4000)) AS tableDescription
             , c.column_id AS columnOrdinal
             , c.name AS columnName
             , CASE WHEN ty.name IN ('varchar', 'char', 'varbinary', 'binary')
                         THEN CONCAT (UPPER (ty.name), N' (', CASE WHEN c.max_length = -1 THEN N'MAX' ELSE CAST (c.max_length AS NVARCHAR (10)) END, N')')
                    WHEN ty.name IN ('nvarchar', 'nchar')
                         THEN CONCAT (UPPER (ty.name), N' (', CASE WHEN c.max_length = -1 THEN N'MAX' ELSE CAST (c.max_length / 2 AS NVARCHAR (10)) END, N')')
                    WHEN ty.name IN ('decimal', 'numeric')
                         THEN CONCAT (UPPER (ty.name), N' (', c.[precision], N', ', c.scale, N')')
                    WHEN ty.name = 'datetime2'
                         THEN CONCAT (N'DATETIME2 (', c.scale, N')')
                    ELSE UPPER (ty.name) END AS dataType
             , c.is_nullable AS isNullable
             , CAST (CASE WHEN EXISTS (SELECT 1 FROM sys.index_columns AS ic JOIN sys.indexes AS i
                                         ON i.object_id = ic.object_id AND i.index_id = ic.index_id
                                        WHERE i.is_primary_key = 1 AND ic.object_id = t.object_id AND ic.column_id = c.column_id)
                          THEN 1 ELSE 0 END AS BIT) AS isPrimaryKey
             , (SELECT TOP (1) CONCAT (rs.name, N'.', rt.name)
                  FROM sys.foreign_key_columns AS fkc
                  JOIN sys.tables  AS rt ON rt.object_id = fkc.referenced_object_id
                  JOIN sys.schemas AS rs ON rs.schema_id = rt.schema_id
                 WHERE fkc.parent_object_id = t.object_id AND fkc.parent_column_id = c.column_id) AS referencesTable
             , CAST (cp.value AS NVARCHAR (4000)) AS columnDescription
          FROM sys.tables  AS t
          JOIN sys.schemas AS s  ON s.schema_id = t.schema_id
          JOIN sys.columns AS c  ON c.object_id = t.object_id
          JOIN sys.types   AS ty ON ty.user_type_id = c.user_type_id
          LEFT JOIN sys.extended_properties AS tp
                 ON tp.major_id = t.object_id AND tp.minor_id = 0 AND tp.class = 1 AND tp.name = N'MS_Description'
          LEFT JOIN sys.extended_properties AS cp
                 ON cp.major_id = t.object_id AND cp.minor_id = c.column_id AND cp.class = 1 AND cp.name = N'MS_Description'
         WHERE s.name = N'dbo'
         ORDER BY t.name, c.column_id;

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
      @SchemaName  = N'dbo'
    , @ObjectType  = N'PROCEDURE'
    , @ObjectName  = N'uspGetDataDictionary'
    , @Description = N'Tables and columns of the dbo schema with their MS_Description text, for the in-application data dictionary.';
GO

IF DATABASE_PRINCIPAL_ID (N'applicationRole') IS NOT NULL
BEGIN
    GRANT EXECUTE ON dbo.uspGetDataDictionary TO applicationRole;
END;
GO
