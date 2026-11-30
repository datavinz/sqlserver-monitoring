-- ============================================================
-- Script       : 24_dbo.Insert_Error_Sql.sql
-- Modulo       : baseline
-- Scopo        : Legge l'error log di SQL Server delle ultime 24 ore e ne
--                registra i messaggi rilevanti in dbo.ERROR_SQLS.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.ERROR_SQLS (10_tabelle.sql); permessi per xp_readerrorlog.
-- Effetti      : inserisce in dbo.ERROR_SQLS i messaggi che contengono le parole
--                del filtro (errori, fallimenti, deadlock, I/O, suspect, critical).
-- Note         : step 5 del job CHECK_DAILY.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Insert_Error_Sql
 AS
 BEGIN
    SET NOCOUNT ON;

    DECLARE @Ieri DATETIME = DATEADD(DAY, -1, GETDATE());
    DECLARE @Oggi DATETIME = GETDATE();

    CREATE TABLE #ErrorLog 
				(
				   LOG_DATE      DATETIME
				  ,PROCESS_INFO  NVARCHAR(100)
				  ,MESSAGGIO     NVARCHAR(MAX)
			    );

    INSERT INTO #ErrorLog
    EXEC xp_readerrorlog 
        0,                  -- Log corrente
        1,                  -- Tipo log: SQL Server
        NULL,               -- Nessun filtro specifico
        NULL,
        @Ieri,              -- Da data
        @Oggi;

    INSERT INTO dbo.ERROR_SQLS (DT_INSERIMENTO, LOG_DATE, PROCESS_INFO, MESSAGGIO)
    SELECT 
         GETDATE()
		,LOG_DATE
        ,PROCESS_INFO
        ,MESSAGGIO
    FROM #ErrorLog
    WHERE 
           MESSAGGIO LIKE '%errore%' 
        OR MESSAGGIO LIKE '%fail%'
        OR MESSAGGIO LIKE '%deadlock%'
        OR MESSAGGIO LIKE '%I/O%' 
        OR MESSAGGIO LIKE '%suspect%'
        OR MESSAGGIO LIKE '%critical%';

    DROP TABLE #ErrorLog;
END;
GO
