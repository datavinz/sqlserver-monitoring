-- ============================================================
-- Script       : 70_job_AUDIT_TRASFERIMENTO.sql
-- Modulo       : server-audit
-- Scopo        : Crea il job AUDIT_TRASFERIMENTO di SQL Server Agent: tre step
--                T-SQL che ogni 10 minuti trasferiscono gli eventi dai file
--                .sqlaudit a dbo.AUDITS, cancellano i file e tolgono i duplicati.
-- Database     : msdb (gli step girano in dbSERVER_MONITOR)
-- Prerequisiti : procedure 30-32 di server-audit/install; operatore di SQL Server
--                Agent {{OPERATORE_AGENT}}; SQL Server Agent attivo.
-- Effetti      : crea il job, i suoi step e la sua pianificazione. Se il job
--                esiste gia' o l'operatore non esiste, termina con errore senza
--                modifiche.
-- Note         : se uno step fallisce il job termina in errore e notifica
--                l'operatore. Lo step 2 cambia la configurazione dell'istanza
--                (xp_cmdshell). AUDIT_BCK_DAILY disabilita il job durante il
--                backup e lo riabilita alla fine. I nomi degli step usano Audit
--                al singolare, le procedure Audits.
-- ============================================================

USE msdb;
GO

SET XACT_ABORT ON;

-- ------------------------------------------------------------
-- Controlli preliminari
-- ------------------------------------------------------------

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = N'AUDIT_TRASFERIMENTO')
BEGIN
    THROW 50001, N'Il job AUDIT_TRASFERIMENTO esiste gia'': nessuna modifica.', 1;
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
     @job_name                   = N'AUDIT_TRASFERIMENTO'
    ,@enabled                    = 1
    ,@notify_level_eventlog      = 0
    ,@notify_level_email         = 2
    ,@notify_email_operator_name = N'{{OPERATORE_AGENT}}'
    ,@category_name              = N'Database Maintenance'
    ,@owner_login_name           = N'sa'
    ,@job_id                     = @job_id OUTPUT;

IF @rc <> 0 THROW 50010, N'sp_add_job non riuscita.', 1;

-- Step 1
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 1
    ,@step_name         = N'Exec_sp_dbo_Trasferimento_Audit_Log'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'EXEC Trasferimento_Audits_Log;'
    ,@on_success_action = 3
    ,@on_fail_action    = 2;

IF @rc <> 0 THROW 50011, N'sp_add_jobstep (step 1) non riuscita.', 1;

-- Step 2
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 2
    ,@step_name         = N'Exec_sp_dbo_Delete_File_Audit_Disco'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'EXEC Delete_File_Audits_Disco;'
    ,@on_success_action = 3
    ,@on_fail_action    = 2;

IF @rc <> 0 THROW 50012, N'sp_add_jobstep (step 2) non riuscita.', 1;

-- Step 3
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 3
    ,@step_name         = N'Exec_sp_dbo_Delete_Dupl_Audit'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'EXEC Delete_Dupl_Audits;'
    ,@on_success_action = 1
    ,@on_fail_action    = 2;

IF @rc <> 0 THROW 50013, N'sp_add_jobstep (step 3) non riuscita.', 1;

EXEC @rc = msdb.dbo.sp_add_jobschedule
     @job_id               = @job_id
    ,@name                 = N'Audit_Logs_Schedule'
    ,@enabled              = 1
    ,@freq_type            = 4
    ,@freq_interval        = 1
    ,@freq_subday_type     = 4
    ,@freq_subday_interval = 10
    ,@active_start_time    = 0
    ,@active_end_time      = 235959;

IF @rc <> 0 THROW 50030, N'sp_add_jobschedule non riuscita.', 1;

EXEC @rc = msdb.dbo.sp_add_jobserver
     @job_id      = @job_id
    ,@server_name = N'(local)';

IF @rc <> 0 THROW 50040, N'sp_add_jobserver non riuscita.', 1;

COMMIT TRANSACTION;
GO
