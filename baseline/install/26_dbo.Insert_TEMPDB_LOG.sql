-- ============================================================
-- Script       : 26_dbo.Insert_TEMPDB_LOG.sql
-- Modulo       : baseline
-- Scopo        : Registra i contatori di scrittura cumulativi dei file di
--                TempDB da sys.dm_io_virtual_file_stats in dbo.TEMPDB_LOG.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.TEMPDB_LOG (10_tabelle.sql).
-- Effetti      : inserisce una riga per file di TempDB.
-- Note         : step 7 del job CHECK_DAILY.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE [dbo].[Insert_TEMPDB_LOG]
AS
	INSERT INTO TEMPDB_LOG (file_tempdb_name, num_of_writes, io_stall_write_ms, avg_write_ms, dt)
	SELECT 
		 file_tempdb_name = mf.name
		,vfs.num_of_writes 
		,vfs.io_stall_write_ms
		,avg_write_ms = CASE 
							WHEN vfs.num_of_writes > 0 THEN 1.0 * vfs.io_stall_write_ms / vfs.num_of_writes 
					   END
		,dt = GETDATE()
	FROM sys.dm_io_virtual_file_stats(NULL,NULL) vfs
	JOIN sys.master_files mf
	ON mf.database_id=vfs.database_id AND mf.file_id=vfs.file_id
	WHERE DB_NAME(vfs.database_id) = 'tempdb';
GO
