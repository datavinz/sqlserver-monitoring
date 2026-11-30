-- ============================================================
-- Script       : 71_job_AUDIT_BCK_DAILY.sql
-- Modulo       : server-audit
-- Scopo        : Crea il job AUDIT_BCK_DAILY di SQL Server Agent: cinque step che
--                ogni giorno alle 06:45 sospendono il trasferimento, aprono il
--                backup, esportano e comprimono gli eventi del giorno precedente,
--                cancellano le righe verificate e riabilitano il trasferimento.
-- Database     : msdb (gli step girano in dbSERVER_MONITOR)
-- Prerequisiti : job AUDIT_TRASFERIMENTO (70_job_AUDIT_TRASFERIMENTO.sql);
--                procedure 41, 43 e 44 di server-audit/install;
--                scripts/audit_bck_daily.bat copiato in C:\Users\{{ACCOUNT_SYS}}\;
--                operatore di SQL Server Agent {{OPERATORE_AGENT}}; SQL Server Agent attivo.
-- Effetti      : crea il job, i suoi step e la sua pianificazione. Se il job
--                esiste gia' o l'operatore non esiste, termina con errore senza
--                modifiche.
-- Note         : uno step che fallisce porta allo step 5 (lo step 3 allo step 4,
--                che chiude come FALLITO il backup rimasto aperto): il
--                trasferimento viene sempre riabilitato e il giudizio finale e'
--                dello step 5. Lo step 3 e' CmdExec senza proxy e gira con
--                l'account del servizio SQL Server Agent.
-- ============================================================

USE msdb;
GO

SET XACT_ABORT ON;

-- ------------------------------------------------------------
-- Controlli preliminari
-- ------------------------------------------------------------

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = N'AUDIT_BCK_DAILY')
BEGIN
    THROW 50001, N'Il job AUDIT_BCK_DAILY esiste gia'': nessuna modifica.', 1;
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
     @job_name                   = N'AUDIT_BCK_DAILY'
    ,@enabled                    = 1
    ,@notify_level_eventlog      = 0
    ,@notify_level_email         = 2
    ,@notify_email_operator_name = N'{{OPERATORE_AGENT}}'
    ,@description                = N'Backup giornaliero degli eventi di audit. Alle 06:45 esporta il giorno locale precedente con watermark e cancella solo le righe esportate e verificate.'
    ,@owner_login_name           = N'sa'
    ,@job_id                     = @job_id OUTPUT;

IF @rc <> 0 THROW 50010, N'sp_add_job non riuscita.', 1;

-- Step 1
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 1
    ,@step_name         = N'Exec_Sp_Disabilita_Job_AUDIT_TRASFERIMENTO'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'EXEC msdb.dbo.sp_update_job
    @job_name = N''AUDIT_TRASFERIMENTO'',
    @enabled  = 0;'
    ,@on_success_action = 3
    ,@on_fail_action    = 4
    ,@on_fail_step_id   = 5;

IF @rc <> 0 THROW 50011, N'sp_add_jobstep (step 1) non riuscita.', 1;

-- Step 2
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 2
    ,@step_name         = N'Exec_Sp_Prepara_Audit_Backup'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'EXEC dbo.Prepara_Audit_Backup;'
    ,@on_success_action = 3
    ,@on_fail_action    = 4
    ,@on_fail_step_id   = 5;

IF @rc <> 0 THROW 50012, N'sp_add_jobstep (step 2) non riuscita.', 1;

-- Step 3
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 3
    ,@step_name         = N'CmdExec_Backup_Audit'
    ,@subsystem         = N'CmdExec'
    ,@command           = N'C:\Users\{{ACCOUNT_SYS}}\audit_bck_daily.bat'
    ,@on_success_action = 3
    ,@on_fail_action    = 4
    ,@on_fail_step_id   = 4;

IF @rc <> 0 THROW 50013, N'sp_add_jobstep (step 3) non riuscita.', 1;

-- Step 4
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 4
    ,@step_name         = N'Exec_Sp_Chiudi_Audit_Backup'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'CHECKPOINT;
EXEC dbo.Chiudi_Audit_Backup;'
    ,@on_success_action = 3
    ,@on_fail_action    = 4
    ,@on_fail_step_id   = 5;

IF @rc <> 0 THROW 50014, N'sp_add_jobstep (step 4) non riuscita.', 1;

-- Step 5
EXEC @rc = msdb.dbo.sp_add_jobstep
     @job_id            = @job_id
    ,@step_id           = 5
    ,@step_name         = N'Exec_Sp_Abilita_Job_e_Verifica_Esito'
    ,@subsystem         = N'TSQL'
    ,@database_name     = N'dbSERVER_MONITOR'
    ,@command           = N'EXEC msdb.dbo.sp_update_job
     @job_name = N''AUDIT_TRASFERIMENTO''
    ,@enabled  = 1;

EXEC dbo.Verifica_Esito_Audit_Backup;'
    ,@on_success_action = 1
    ,@on_fail_action    = 2;

IF @rc <> 0 THROW 50015, N'sp_add_jobstep (step 5) non riuscita.', 1;

EXEC @rc = msdb.dbo.sp_add_jobschedule
     @job_id            = @job_id
    ,@name              = N'AUDIT_BCK_DAILY_plan'
    ,@enabled           = 1
    ,@freq_type         = 4
    ,@freq_interval     = 1
    ,@freq_subday_type  = 1
    ,@active_start_time = 64500;

IF @rc <> 0 THROW 50030, N'sp_add_jobschedule non riuscita.', 1;

EXEC @rc = msdb.dbo.sp_add_jobserver
     @job_id      = @job_id
    ,@server_name = N'(local)';

IF @rc <> 0 THROW 50040, N'sp_add_jobserver non riuscita.', 1;

COMMIT TRANSACTION;
GO
