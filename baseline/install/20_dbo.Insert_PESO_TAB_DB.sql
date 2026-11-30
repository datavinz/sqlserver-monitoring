-- ============================================================
-- Script       : 20_dbo.Insert_PESO_TAB_DB.sql
-- Modulo       : baseline
-- Scopo        : Rileva peso (GB) e righe di ogni tabella di ogni database
--                online e li registra in dbo.PESO_TAB_DB.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.PESO_TAB_DB (10_tabelle.sql).
-- Effetti      : inserisce una riga per tabella e giorno.
-- Note         : step 1 del job CHECK_DAILY.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE [dbo].[Insert_PESO_TAB_DB] 
AS
DECLARE @sql NVARCHAR(MAX) = N'';
DECLARE @dbName NVARCHAR(128);

-- Cursore per iterare su tutti i database online (inclusi quelli di sistema se necessario)
DECLARE db_cursor CURSOR FOR
SELECT name
FROM sys.databases
WHERE state_desc = 'ONLINE'; -- Consideriamo tutti i database online

-- Apriamo il cursore
OPEN db_cursor;
FETCH NEXT FROM db_cursor INTO @dbName;

-- Iteriamo su ogni database
WHILE @@FETCH_STATUS = 0
BEGIN
    -- Costruiamo la query dinamica per ogni database
    SET @sql += N'
    USE ' + QUOTENAME(@dbName) + N';

    IF DB_NAME() = ''tempdb''
		BEGIN
			PRINT(''tempdb'')	
		END
    ELSE
		BEGIN
        ;WITH TableSizes AS (
                        SELECT 
                            ''' + @dbName + ''' AS DB,
                            t.name AS TAB,
                            CAST(GETDATE() AS DATE) AS DT,
                            SUM(a.total_pages) * 8.0 / 1024 / 1024 AS GB,
                            p.rows AS RIGHE
                        FROM 
                            sys.tables t
                        INNER JOIN      
                            sys.indexes i ON t.object_id = i.object_id
                        INNER JOIN 
                            sys.partitions p ON i.object_id = p.object_id AND i.index_id = p.index_id
                        INNER JOIN 
                            sys.allocation_units a ON p.partition_id = a.container_id
                        GROUP BY 
                            t.name, p.rows
                      )
        -- Inseriamo i risultati nella tabella temporanea
        INSERT INTO dbSERVER_MONITOR.dbo.PESO_TAB_DB(DB, TAB, DT, GB, RIGHE)
        SELECT 
            DB,
            TAB,
            DT,
            CAST(GB AS DECIMAL(10, 2)) AS GB,
            RIGHE 
        FROM 
            TableSizes;
		END
    ';

    FETCH NEXT FROM db_cursor INTO @dbName;
END;

-- Chiudiamo e deallochiamo il cursore
CLOSE db_cursor;
DEALLOCATE db_cursor;

-- Eseguiamo la query dinamica
EXEC sp_executesql @sql;
GO
