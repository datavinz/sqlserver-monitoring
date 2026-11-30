-- ============================================================
-- Script       : 73_job_MORNING_REPORT.sql
-- Modulo       : baseline
-- Scopo        : Crea il job MORNING_REPORT di SQL Server Agent: uno step T-SQL
--                che esegue dbo.Mail_Morning_Report ogni giorno alle 09:03.
-- Database     : msdb (gli step girano in dbSERVER_MONITOR)
-- Prerequisiti : dbo.Mail_Morning_Report (60_dbo.Mail_Morning_Report.sql); SQL
--                Server Agent attivo.
-- Effetti      : crea il job, il suo step e la sua pianificazione. Se il job
--                esiste gia', termina con errore senza modifiche.
-- Note         : l'orario segue CHECK_DAILY (08:55) e AUDIT_UTENTI_MERGE (09:00),
--                di cui il report legge i risultati.
-- ============================================================

USE msdb;
GO

SET XACT_ABORT ON;

-- ------------------------------------------------------------
-- Controlli preliminari
-- ------------------------------------------------------------

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = N'MORNING_REPORT')
BEGIN
    THROW 50001, N'Il job MORNING_REPORT esiste gia'': nessuna modifica.', 1;
END;

IF DB_ID(N'dbSERVER_MONITOR') IS NULL
BEGIN
    THROW 50002, N'Il database dbSERVER_MONITOR non esiste: eseguire prima common/install.', 1;
END;

-- ------------------------------------------------------------
-- Creazione del job in un'unica transazione
-- ------------------------------------------------------------

DECLARE
     @rc      INT
    ,@job_id  UNIQUEIDENTIFIER;

BEGIN TRANSACTION;

EXEC @rc = msdb.dbo.sp_add_job
     @job_name              = N'MORNING_REPORT'
    ,@enabled               = 1
    ,@notify_level_eventlog = 2
    ,@description           = N'Invio report mattutino KPI via email HTML - Gira dopo CHECK_DAILY'
    ,@owner_login_name      = N'sa'
    ,@job_id                = @job_id OUTPUT;

IF @rc <> 0 THROW 50010, N'sp_add_job non riuscita.', 1;

-- Step 1
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 1
    ,@step_name         = N'Exec_sp_Mail_Morning_Report;'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'EXEC dbo.Mail_Morning_Report;'
    ,@on_success_action = 1
    ,@on_fail_action    = 2;

IF @rc <> 0 THROW 50011, N'sp_add_jobstep (step 1) non riuscita.', 1;

EXEC @rc = msdb.dbo.sp_add_jobschedule
     @job_id            = @job_id
    ,@name              = N'MORNING_REPORT_Plan'
    ,@enabled           = 1
    ,@freq_type         = 4
    ,@freq_interval     = 1
    ,@freq_subday_type  = 1
    ,@active_start_time = 90300;

IF @rc <> 0 THROW 50030, N'sp_add_jobschedule non riuscita.', 1;

EXEC @rc = msdb.dbo.sp_add_jobserver
     @job_id      = @job_id
    ,@server_name = N'(local)';

IF @rc <> 0 THROW 50040, N'sp_add_jobserver non riuscita.', 1;

COMMIT TRANSACTION;
GO
