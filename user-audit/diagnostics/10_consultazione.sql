-- ============================================================
-- Script       : 10_consultazione.sql
-- Modulo       : user-audit
-- Scopo        : Query di consultazione e controllo di dbo.AUDIT_UTENTI:
--                situazione corrente, storico e variazioni, conteggi e
--                controllo dei duplicati, esempi di uso operativo.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.AUDIT_UTENTI alimentata da dbo.Merge_Permessi_Utenti.
-- Effetti      : nessuno: sola lettura. Gli esempi della sezione 4 sono
--                commentati; '<login>' e '<database>' vanno sostituiti.
-- ============================================================

USE dbSERVER_MONITOR;
GO

-- ============================================================
-- SEZIONE 1 - CONSULTAZIONE CORRENTE
-- ============================================================

-- 1a. Situazione corrente completa per login
SELECT

     source_instance
    ,server_role
    ,server_permission
    ,database_name
    ,db_user
    ,db_role
    ,db_permission
    ,object_permission
    ,is_disabled
    ,data_inizio_validita

FROM dbo.AUDIT_UTENTI
WHERE (1=1)
-- AND server_login = '<login>'
AND is_current   = 1

ORDER BY database_name, server_role, db_role;

-- 1b. Tutti i sysadmin correnti
SELECT

     source_instance
    ,server_login
    ,login_type
    ,is_disabled
    ,server_permission

FROM dbo.AUDIT_UTENTI
WHERE (1=1)
AND server_role = 'sysadmin'
AND is_current  = 1

ORDER BY source_instance, server_login;

-- 1c. Tutti gli utenti con permessi espliciti su oggetti in un database
SELECT

     server_login
    ,db_user
    ,db_role
    ,db_permission
    ,object_permission

FROM dbo.AUDIT_UTENTI
WHERE (1=1)
AND database_name    = '<database>'
AND is_current       = 1
AND object_permission != 'N/A'

ORDER BY server_login;

-- 1d. Distribuzione utenti con permessi espliciti per database
SELECT

     database_name
    ,utenti_con_perm = COUNT(DISTINCT server_login)

FROM dbo.AUDIT_UTENTI
WHERE (1=1)
AND is_current       = 1
AND server_role      = 'N/A'
AND (db_permission != 'N/A' OR object_permission != 'N/A')

GROUP BY database_name
ORDER BY utenti_con_perm DESC, database_name;

-- 1e. Utenti con permessi server-level oltre CONNECT SQL
SELECT

     source_instance
    ,server_login
    ,server_role
    ,server_permission

FROM dbo.AUDIT_UTENTI
WHERE (1=1)
AND is_current        = 1
AND database_name     = 'N/A'
AND server_permission != 'N/A'
AND server_permission != 'GRANT:CONNECT SQL'

ORDER BY source_instance, server_login;

-- 1f. Utenti con DENY esplicito (evento di sicurezza rilevante)
SELECT

     source_instance
    ,server_login
    ,database_name
    ,db_role
    ,db_permission
    ,object_permission
    ,server_permission

FROM dbo.AUDIT_UTENTI
WHERE (1=1)
AND is_current = 1
AND (   db_permission     LIKE '%DENY:%'
     OR object_permission LIKE '%DENY:%'
     OR server_permission LIKE '%DENY:%')

ORDER BY source_instance, server_login, database_name;

-- ============================================================
-- SEZIONE 2 - STORICO E VARIAZIONI
-- ============================================================

-- 2a. Storico completo per login
SELECT

     source_instance
    ,server_role
    ,server_permission
    ,database_name
    ,db_role
    ,db_permission
    ,object_permission
    ,data_inizio_validita
    ,data_fine_validita
    ,is_current

FROM dbo.AUDIT_UTENTI
WHERE server_login = '<login>'

ORDER BY database_name, db_role, data_inizio_validita;

-- 2b. Variazioni rilevate nell'ultima esecuzione
SELECT

     source_instance
    ,server_login
    ,server_role
    ,database_name
    ,db_role
    ,db_permission
    ,object_permission
    ,data_inizio_validita
    ,data_fine_validita
    ,is_current

FROM dbo.AUDIT_UTENTI
WHERE data_inserimento >= CAST(GETDATE() AS DATE)

ORDER BY source_instance, server_login, database_name;

-- 2c. Record chiusi oggi (permessi revocati, utenti rimossi, attributi cambiati)
SELECT

     source_instance
    ,server_login
    ,server_role
    ,database_name
    ,db_role
    ,db_permission
    ,object_permission
    ,data_inizio_validita
    ,data_fine_validita

FROM dbo.AUDIT_UTENTI
WHERE (1=1)
AND is_current        = 0
AND data_fine_validita >= CAST(GETDATE() AS DATE)

ORDER BY source_instance, server_login, database_name;

-- ============================================================
-- SEZIONE 3 - CONTEGGI E SANITA'
-- ============================================================

-- 3a. Totali per istanza
SELECT

     source_instance
    ,righe_correnti  = SUM(CASE WHEN is_current = 1 THEN 1 ELSE 0 END)
    ,righe_chiuse    = SUM(CASE WHEN is_current = 0 THEN 1 ELSE 0 END)
    ,totale          = COUNT(*)

FROM dbo.AUDIT_UTENTI

GROUP BY source_instance
ORDER BY source_instance;

-- 3b. Controllo duplicati sulla chiave naturale (deve restituire 0 righe)
SELECT

     source_instance
    ,server_login
    ,server_role
    ,database_name
    ,db_role
    ,duplicati = COUNT(*)

FROM dbo.AUDIT_UTENTI
WHERE is_current = 1

GROUP BY source_instance, server_login, server_role, database_name, db_role
HAVING COUNT(*) > 1

ORDER BY source_instance, server_login;

-- ============================================================
-- SEZIONE 4 - GESTIONE OPERATIVA (ESEMPI)
-- ============================================================

-- 4a. Verifica permessi prima di una revoca
/*
SELECT *
FROM dbo.AUDIT_UTENTI
WHERE (1=1)
AND server_login = '<login>'
AND is_current   = 1
ORDER BY database_name, db_role;
*/

-- 4b. Job di proprieta' di una login specifica
/*
SELECT
     job_name       = J.name
    ,is_enabled     = J.enabled
    ,data_creazione = J.date_created
    ,data_modifica  = J.date_modified
    ,descrizione    = J.description
FROM msdb.dbo.sysjobs AS J
INNER JOIN sys.server_principals AS SP
    ON SP.sid = J.owner_sid
WHERE SP.name = '<login>'
ORDER BY J.name;
*/

-- 4c. Esecuzione manuale procedura SCD2 dopo modifica permessi
/*
EXEC dbSERVER_MONITOR.dbo.Merge_Permessi_Utenti;
*/
