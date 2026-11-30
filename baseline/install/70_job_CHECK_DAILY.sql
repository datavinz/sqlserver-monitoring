-- ============================================================
-- Script       : 70_job_CHECK_DAILY.sql
-- Modulo       : baseline
-- Scopo        : Crea il job CHECK_DAILY di SQL Server Agent: otto step T-SQL
--                che eseguono le procedure di raccolta della baseline ogni
--                giorno alle 08:55.
-- Database     : msdb (gli step girano in dbSERVER_MONITOR)
-- Prerequisiti : procedure 20-27 di baseline/install; operatore di SQL Server
--                Agent {{OPERATORE_AGENT}}; SQL Server Agent attivo.
-- Effetti      : crea il job, i suoi step e la sua pianificazione. Se il job
--                esiste gia' o l'operatore non esiste, termina con errore senza
--                modifiche.
-- Note         : gli step 1-7 proseguono allo step successivo anche in caso di
--                errore, perche' una raccolta che fallisce non deve fermare le
--                altre; l'esito del job e' quello dell'ultimo step e la notifica
--                all'operatore parte solo se fallisce lo step 8. Gli errori
--                degli altri step si leggono nella cronologia del job.
-- ============================================================

USE msdb;
GO

SET XACT_ABORT ON;

-- ------------------------------------------------------------
-- Controlli preliminari
-- ------------------------------------------------------------

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = N'CHECK_DAILY')
BEGIN
    THROW 50001, N'Il job CHECK_DAILY esiste gia'': nessuna modifica.', 1;
END;

IF DB_ID(N'dbSERVER_MONITOR') IS NULL
BEGIN
    THROW 50002, N'Il database dbSERVER_MONITOR non esiste: eseguire prima common/install.', 1;
END;

IF NOT EXISTS (SELECT 1 FROM msdb.dbo.sysoperators WHERE name = N'{{OPERATORE_AGENT}}')
BEGIN
    THROW 50003, N'L''operatore {{OPERATORE_AGENT}} non esiste: crearlo prima del job.', 1;
END;

-- ------------------------------------------------------------
-- Creazione del job in un'unica transazione
-- ------------------------------------------------------------

DECLARE
     @rc      INT
    ,@job_id  UNIQUEIDENTIFIER;

BEGIN TRANSACTION;

EXEC @rc = msdb.dbo.sp_add_job
     @job_name                   = N'CHECK_DAILY'
    ,@enabled                    = 1
    ,@notify_level_eventlog      = 0
    ,@notify_level_email         = 2
    ,@notify_email_operator_name = N'{{OPERATORE_AGENT}}'
    ,@owner_login_name           = N'sa'
    ,@job_id                     = @job_id OUTPUT;

IF @rc <> 0 THROW 50010, N'sp_add_job non riuscita.', 1;

-- Step 1
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 1
    ,@step_name         = N'Exec_Insert_PESO_TAB_DB'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'EXEC Insert_PESO_TAB_DB;'
    ,@on_success_action = 3
    ,@on_fail_action    = 3;

IF @rc <> 0 THROW 50011, N'sp_add_jobstep (step 1) non riuscita.', 1;

-- Step 2
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 2
    ,@step_name         = N'Exec_Insert_PESO_DB'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'EXEC Insert_PESO_DB;'
    ,@on_success_action = 3
    ,@on_fail_action    = 3;

IF @rc <> 0 THROW 50012, N'sp_add_jobstep (step 2) non riuscita.', 1;

-- Step 3
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 3
    ,@step_name         = N'Exec_Insert_WAITSTATS'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'EXEC Insert_WAITSTATS;'
    ,@on_success_action = 3
    ,@on_fail_action    = 3;

IF @rc <> 0 THROW 50013, N'sp_add_jobstep (step 3) non riuscita.', 1;

-- Step 4
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 4
    ,@step_name         = N'Exec_Insert_QUERYSTATS'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'EXEC Insert_QUERYSTATS'
    ,@on_success_action = 3
    ,@on_fail_action    = 3;

IF @rc <> 0 THROW 50014, N'sp_add_jobstep (step 4) non riuscita.', 1;

-- Step 5
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 5
    ,@step_name         = N'Exec_Insert_ERROR_SQL'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'EXEC Insert_Error_Sql'
    ,@on_success_action = 3
    ,@on_fail_action    = 3;

IF @rc <> 0 THROW 50015, N'sp_add_jobstep (step 5) non riuscita.', 1;

-- Step 6
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 6
    ,@step_name         = N'Exec_Insert_JOB_LOG'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'EXEC Insert_JOB_LOG;'
    ,@on_success_action = 3
    ,@on_fail_action    = 3;

IF @rc <> 0 THROW 50016, N'sp_add_jobstep (step 6) non riuscita.', 1;

-- Step 7
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 7
    ,@step_name         = N'Exec_Insert_TEMPDB_LOG'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'EXEC Insert_TEMPDB_LOG;'
    ,@on_success_action = 3
    ,@on_fail_action    = 3;

IF @rc <> 0 THROW 50017, N'sp_add_jobstep (step 7) non riuscita.', 1;

-- Step 8
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 8
    ,@step_name         = N'Exec_Insert_MSSQL_START_TIME'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'EXEC Insert_MSSQL_START_TIME;'
    ,@on_success_action = 1
    ,@on_fail_action    = 2;

IF @rc <> 0 THROW 50018, N'sp_add_jobstep (step 8) non riuscita.', 1;

EXEC @rc = msdb.dbo.sp_add_jobschedule
     @job_id            = @job_id
    ,@name              = N'CHECK_DAILY_Plan'
    ,@enabled           = 1
    ,@freq_type         = 4
    ,@freq_interval     = 1
    ,@freq_subday_type  = 1
    ,@active_start_time = 85500;

IF @rc <> 0 THROW 50030, N'sp_add_jobschedule non riuscita.', 1;

EXEC @rc = msdb.dbo.sp_add_jobserver
     @job_id      = @job_id
    ,@server_name = N'(local)';

IF @rc <> 0 THROW 50040, N'sp_add_jobserver non riuscita.', 1;

COMMIT TRANSACTION;
GO
