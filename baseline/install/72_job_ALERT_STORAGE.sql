-- ============================================================
-- Script       : 72_job_ALERT_STORAGE.sql
-- Modulo       : baseline
-- Scopo        : Crea il job ALERT_STORAGE di SQL Server Agent: uno step T-SQL
--                che esegue dbo.Alert_storage ogni 5 minuti, tutto il giorno.
-- Database     : msdb (gli step girano in dbSERVER_MONITOR)
-- Prerequisiti : dbo.Alert_storage (40_dbo.Alert_storage.sql); SQL Server Agent
--                attivo.
-- Effetti      : crea il job, il suo step e la sua pianificazione. Se il job
--                esiste gia', termina con errore senza modifiche.
-- Note         : nessuna notifica del job: l'alert e' inviato dalla procedura.
-- ============================================================

USE msdb;
GO

SET XACT_ABORT ON;

-- ------------------------------------------------------------
-- Controlli preliminari
-- ------------------------------------------------------------

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = N'ALERT_STORAGE')
BEGIN
    THROW 50001, N'Il job ALERT_STORAGE esiste gia'': nessuna modifica.', 1;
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
     @job_name              = N'ALERT_STORAGE'
    ,@enabled               = 1
    ,@notify_level_eventlog = 0
    ,@owner_login_name      = N'sa'
    ,@job_id                = @job_id OUTPUT;

IF @rc <> 0 THROW 50010, N'sp_add_job non riuscita.', 1;

-- Step 1
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 1
    ,@step_name         = N'Exec_Alert_Storage'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'EXEC Alert_Storage;'
    ,@on_success_action = 1
    ,@on_fail_action    = 2;

IF @rc <> 0 THROW 50011, N'sp_add_jobstep (step 1) non riuscita.', 1;

EXEC @rc = msdb.dbo.sp_add_jobschedule
     @job_id               = @job_id
    ,@name                 = N'ALERT_STORAGE_Plan'
    ,@enabled              = 1
    ,@freq_type            = 4
    ,@freq_interval        = 1
    ,@freq_subday_type     = 4
    ,@freq_subday_interval = 5
    ,@active_start_time    = 0;

IF @rc <> 0 THROW 50030, N'sp_add_jobschedule non riuscita.', 1;

EXEC @rc = msdb.dbo.sp_add_jobserver
     @job_id      = @job_id
    ,@server_name = N'(local)';

IF @rc <> 0 THROW 50040, N'sp_add_jobserver non riuscita.', 1;

COMMIT TRANSACTION;
GO
