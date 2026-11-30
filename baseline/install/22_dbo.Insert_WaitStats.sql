-- ============================================================
-- Script       : 22_dbo.Insert_WaitStats.sql
-- Modulo       : baseline
-- Scopo        : Registra la fotografia giornaliera delle attese rilevanti da
--                sys.dm_os_wait_stats in dbo.WAITSTATS.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.WAITSTATS (10_tabelle.sql).
-- Effetti      : inserisce una riga per tipo di attesa.
-- Note         : step 3 del job CHECK_DAILY.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Insert_WaitStats
	AS
	INSERT INTO dbo.WAITSTATS  (DT, WAIT_TYPE, WAIT_TIME_TOT, ESECUZIONI_WAIT, WAIT_TIME_AVG)
	SELECT 
		 DT                 = CAST(GETDATE() AS DATE)
		,WAIT_TYPE          = wait_type
		,TEMPO_TOTALE_MS    = wait_time_ms
		,ESECUZIONI_WAIT    = waiting_tasks_count
		,WAIT_TIME_AVG     = 
							 CASE 
						 		WHEN waiting_tasks_count > 0 
						 		THEN CAST(wait_time_ms AS DECIMAL(18,2)) / waiting_tasks_count
						 		ELSE 0 
							 END
	FROM sys.dm_os_wait_stats
	WHERE WAIT_TYPE IN 
						(
						  'PAGEIOLATCH_SH', 'PAGEIOLATCH_EX',
						  'LCK_M_X', 'LCK_M_S',
						  'CXPACKET', 'CXCONSUMER',
						  'ASYNC_NETWORK_IO', 'WRITELOG',
						  'SOS_SCHEDULER_YIELD', 'THREADPOOL',
						  'RESOURCE_SEMAPHORE'
						)
	AND waiting_tasks_count > 0;
GO
