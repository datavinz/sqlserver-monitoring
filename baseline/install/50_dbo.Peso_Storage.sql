-- ============================================================
-- Script       : 50_dbo.Peso_Storage.sql
-- Modulo       : baseline
-- Scopo        : Restituisce il peso totale corrente dell'istanza: database piu'
--                backup delle ultime 24 ore.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : nessuno.
-- Effetti      : nessuno: sola lettura.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Peso_Storage
	AS
	WITH 
	A AS ( -- DATABASE
			SELECT 
				nome = DB_NAME(mf.database_id),
				tipo_file = mf.type_desc,
				GB = 
					CASE 
						WHEN mf.database_id = DB_ID('tempdb') THEN
							SUM(vfs.size_on_disk_bytes) / 1024.0 / 1024 / 1024 -- Converte byte in GB
						ELSE
							SUM(mf.size) * 8.0 / 1024 / 1024 -- Converte pagine in GB
					END,
				DT = GETDATE(),
				GB_PRECEDENTE = NULL
			FROM sys.master_files mf
			LEFT JOIN sys.dm_io_virtual_file_stats(NULL, NULL) vfs
				ON mf.database_id = vfs.database_id AND mf.file_id = vfs.file_id
			GROUP BY mf.database_id, mf.type_desc
		) -- SELECT SUM(GB) FROM A; -- !!!!!! VERIFICA IL PESO ATTUALE --


	,B AS ( -- BACKUP

			SELECT
				bs.database_name AS nomeDatabase,
				ROUND(SUM(bs.backup_size) / 1024.0 / 1024 / 1024, 2) AS DimensioneBackup_GB,
				COUNT(*) AS NumeroBackup
			FROM
				msdb.dbo.backupset bs
			WHERE
				bs.backup_finish_date >= DATEADD(day, -1, GETDATE())
			GROUP BY
				bs.database_name
		 )


	,C AS (
			SELECT GB_BCK = SUM(DimensioneBackup_GB)  FROM B
		  )


	,D AS (
			SELECT GB_DB = SUM(GB) FROM A
		  )


	,E AS (
			SELECT * FROM D UNION ALL SELECT * FROM C
		  )
	SELECT
		 TOTAL_GB = SUM(GB_DB) 
	FROM E 
GO
