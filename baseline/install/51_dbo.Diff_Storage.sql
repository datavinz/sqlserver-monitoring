-- ============================================================
-- Script       : 51_dbo.Diff_Storage.sql
-- Modulo       : baseline
-- Scopo        : Confronta il peso attuale di ogni database (dati e log) con
--                quello registrato in dbo.PESO_DB @giorni giorni prima.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.PESO_DB alimentata da dbo.Insert_PESO_DB.
-- Effetti      : nessuno: sola lettura.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Diff_Storage (@giorni INT)
	AS
	WITH 
	A AS
			(
				SELECT 
					nome      = DB_NAME(mf.database_id) COLLATE Latin1_General_CI_AS_KS_WS,
					tipo_file = mf.type_desc COLLATE Latin1_General_CI_AS_KS_WS,
					GB        = 
						CASE 
							WHEN mf.database_id = DB_ID('tempdb') THEN
								SUM(vfs.size_on_disk_bytes) / 1024.0 / 1024 / 1024 -- Converte byte in GB
							ELSE
								SUM(mf.size) * 8.0 / 1024 / 1024 -- Converte pagine in GB
						END,
					DT        = GETDATE()
				FROM sys.master_files mf
				LEFT JOIN sys.dm_io_virtual_file_stats(NULL, NULL) vfs
					ON mf.database_id = vfs.database_id 
					AND mf.file_id = vfs.file_id
				GROUP BY mf.database_id, mf.type_desc
			)

	,B AS 
			(
				SELECT 
					nome,
					tipo_file,
					GB,
					DT
				FROM PESO_DB
				WHERE DT = DATEADD(DAY, - @giorni, (SELECT MAX(DT) FROM PESO_DB))
			)

	,C AS
			(
				SELECT 
					A.nome, 
					A.tipo_file, 
					data_odierna = CAST(A.DT AS DATE), 
					gb_odierno = A.GB, 
					data_passata = B.DT, 
					gb_passato = B.GB 
				FROM A
				LEFT JOIN B 
				ON A.nome  = B.nome
				AND A.tipo_file = B.tipo_file
				-- WHERE  B.GB > 1
			)

	SELECT 
		 nome
		,tipo_file
		,data_passata
		,gb_passato 

		,data_odierna
		,gb_odierno
		,CASE WHEN (gb_odierno - gb_passato) > 0 THEN '+' ELSE '-' END AS segno
		,ABS(gb_odierno - gb_passato) AS differenza
	FROM C
	ORDER BY 8 DESC
GO
