-- ============================================================
-- Script       : 50_permessi_bcp_audits.sql
-- Modulo       : server-audit
-- Scopo        : Crea l'utente bcp_audits e gli concede i quattro permessi usati
--                da scripts/audit_bck_daily.bat: lettura del backup aperto,
--                export dalla funzione, registrazione dell'esito.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : login SQL bcp_audits sull'istanza, che nessuno script crea (la
--                credenziale non si scrive nei file);
--                dbo.fn_Audit_Da_Esportare e dbo.Registra_Export_Audit_Backup.
-- Effetti      : crea l'utente se manca e concede i permessi; i GRANT ripetuti
--                non cambiano nulla. Non revoca altri permessi.
-- Note         : nessun ruolo e nessun permesso su dbo.AUDITS: funzione e
--                procedura vi accedono con la catena di proprieta' dello schema
--                dbo, quindi il login legge solo le righe del backup aperto e non
--                puo' cancellarle.
-- ============================================================

USE dbSERVER_MONITOR;
GO

IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = N'bcp_audits')
BEGIN
    CREATE USER bcp_audits FOR LOGIN bcp_audits;
END;
GO

GRANT CONNECT                                            TO bcp_audits;
GRANT SELECT  ON OBJECT::dbo.AUDIT_BACKUP_LOG             TO bcp_audits;
GRANT SELECT  ON OBJECT::dbo.fn_Audit_Da_Esportare        TO bcp_audits;
GRANT EXECUTE ON OBJECT::dbo.Registra_Export_Audit_Backup TO bcp_audits;
GO
