-- ============================================================
-- Script       : 27_dbo.Insert_MSSQL_START_TIME.sql
-- Modulo       : baseline
-- Scopo        : Registra in dbo.MSSQL_START_TIME l'ora di avvio dell'istanza,
--                solo se e' cambiata dall'ultima rilevazione.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.MSSQL_START_TIME (10_tabelle.sql).
-- Effetti      : inserisce una riga dopo ogni riavvio.
-- Note         : step 8 del job CHECK_DAILY.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Insert_MSSQL_START_TIME
 AS
	DECLARE @FLAG INT;

	WITH A AS
	(
		SELECT sqlserver_start_time FROM sys.dm_os_sys_info 
		EXCEPT
		SELECT sqlserver_start_time FROM MSSQL_START_TIME 
	) 
	SELECT @FLAG = COUNT(*) FROM A

	IF @FLAG = 1 
		INSERT INTO MSSQL_START_TIME
		SELECT 
			* 
		FROM
			(
				SELECT sqlserver_start_time FROM  sys.dm_os_sys_info 
				EXCEPT
				SELECT sqlserver_start_time FROM MSSQL_START_TIME 
			) AS TB1;
GO
