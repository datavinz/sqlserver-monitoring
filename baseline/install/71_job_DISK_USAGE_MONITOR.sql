-- ============================================================
-- Script       : 71_job_DISK_USAGE_MONITOR.sql
-- Modulo       : baseline
-- Scopo        : Crea il job DISK_USAGE_MONITOR di SQL Server Agent: uno step
--                T-SQL che esegue dbo.Extract_Use_Disks ogni 10 minuti dalle
--                17:45 alle 04:00 e una volta alle 09:00.
-- Database     : msdb (gli step girano in dbSERVER_MONITOR)
-- Prerequisiti : dbo.Extract_Use_Disks (30_dbo.Extract_Use_Disks.sql); SQL
--                Server Agent attivo.
-- Effetti      : crea il job, il suo step e due pianificazioni. Se il job esiste
--                gia', termina con errore senza modifiche.
-- Note         : ogni esecuzione abilita xp_cmdshell, se e' disattivato, e lo
--                riporta al valore di partenza (vedi 30_dbo.Extract_Use_Disks.sql).
-- ============================================================

USE msdb;
GO

SET XACT_ABORT ON;

-- ------------------------------------------------------------
-- Controlli preliminari
-- ------------------------------------------------------------

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = N'DISK_USAGE_MONITOR')
BEGIN
    THROW 50001, N'Il job DISK_USAGE_MONITOR esiste gia'': nessuna modifica.', 1;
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
     @job_name              = N'DISK_USAGE_MONITOR'
    ,@enabled               = 1
    ,@notify_level_eventlog = 2
    ,@description           = N'Rileva spazio disco C/D/E/S ogni 10 minuti e storicizza in dbSERVER_MONITOR.dbo.DISK_USAGE_LOG'
    ,@owner_login_name      = N'sa'
    ,@job_id                = @job_id OUTPUT;

IF @rc <> 0 THROW 50010, N'sp_add_job non riuscita.', 1;

-- Step 1
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 1
    ,@step_name         = N'Esegui_Extract_Use_Disks'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'EXEC dbSERVER_MONITOR.dbo.Extract_Use_Disks;'
    ,@on_success_action = 1
    ,@on_fail_action    = 2;

IF @rc <> 0 THROW 50011, N'sp_add_jobstep (step 1) non riuscita.', 1;

EXEC @rc = msdb.dbo.sp_add_jobschedule
     @job_id               = @job_id
    ,@name                 = N'Disk_Monitor_Plan'
    ,@enabled              = 1
    ,@freq_type            = 4
    ,@freq_interval        = 1
    ,@freq_subday_type     = 4
    ,@freq_subday_interval = 10
    ,@active_start_time    = 174500
    ,@active_end_time      = 40059;

IF @rc <> 0 THROW 50030, N'sp_add_jobschedule non riuscita.', 1;

EXEC @rc = msdb.dbo.sp_add_jobschedule
     @job_id            = @job_id
    ,@name              = N'DISK_USAGE_MONITOR'
    ,@enabled           = 1
    ,@freq_type         = 4
    ,@freq_interval     = 1
    ,@freq_subday_type  = 1
    ,@active_start_time = 90000;

IF @rc <> 0 THROW 50031, N'sp_add_jobschedule non riuscita.', 1;

EXEC @rc = msdb.dbo.sp_add_jobserver
     @job_id      = @job_id
    ,@server_name = N'(local)';

IF @rc <> 0 THROW 50040, N'sp_add_jobserver non riuscita.', 1;

COMMIT TRANSACTION;
GO
