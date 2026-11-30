-- ============================================================
-- Script       : 23_dbo.Insert_QueryStats.sql
-- Modulo       : baseline
-- Scopo        : Registra le 10 query piu' costose per CPU da
--                sys.dm_exec_query_stats in dbo.QUERYSTATS.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.QUERYSTATS (10_tabelle.sql).
-- Effetti      : inserisce 10 righe.
-- Note         : step 4 del job CHECK_DAILY.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Insert_QueryStats
 AS
 BEGIN
    INSERT INTO dbo.QUERYSTATS
    (
         DT
        ,QUERY_HASH
        ,SQL_TEXT
        ,CPU_MS_TOTALI
        ,LETTURE_LOGICHE
        ,ESECUZIONI
        ,CPU_MEDIO_MS
        ,LETTURE_MEDIE
    )

    SELECT TOP 10
         DT                = CONVERT(DATE, GETDATE())
        ,QUERY_HASH        = qs.query_hash
        ,SQL_TEXT          = LEFT(st.text, 4000)
        ,CPU_MS_TOTALI     = qs.total_worker_time / 1000
        ,LETTURE_LOGICHE   = qs.total_logical_reads
        ,ESECUZIONI        = qs.execution_count
        ,CPU_MEDIO_MS      = (qs.total_worker_time * 1.0 / qs.execution_count) / 1000
        ,LETTURE_MEDIE     = qs.total_logical_reads * 1.0 / qs.execution_count
    FROM sys.dm_exec_query_stats AS qs
    CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
    WHERE qs.execution_count > 0
    ORDER BY qs.total_worker_time DESC;
END
GO
