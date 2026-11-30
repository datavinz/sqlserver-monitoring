-- ============================================================
-- Script       : 40_dbo.fn_Audit_Da_Esportare.sql
-- Modulo       : server-audit
-- Scopo        : Funzione inline: le righe di dbo.AUDITS da esportare per un
--                backup IN_CORSO di dbo.AUDIT_BACKUP_LOG (event_time da inizio_utc
--                a fine_utc escluso, ID fino a max_id).
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.AUDITS e dbo.AUDIT_BACKUP_LOG (20_tabelle.sql).
-- Effetti      : crea la funzione; la funzione e' in sola lettura.
-- Note         : sorgente dell'export bcp di scripts/audit_bck_daily.bat. Le nove
--                colonne hanno l'ordine e i tipi di dbo.AUDITS: il file bcp in
--                formato nativo si ricarica con bcp in in una tabella con la
--                stessa struttura.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER FUNCTION dbo.fn_Audit_Da_Esportare
(
    @id_backup INT
)
RETURNS TABLE
AS
RETURN
(
    SELECT

         AUD.event_time
        ,AUD.action_id
        ,AUD.succeeded
        ,AUD.session_id
        ,AUD.server_principal_name
        ,AUD.database_name
        ,AUD.object_name
        ,AUD.[statement]
        ,AUD.ID

    FROM dbo.AUDITS                 AS AUD
    INNER JOIN dbo.AUDIT_BACKUP_LOG AS BCK
    ON AUD.event_time >= BCK.inizio_utc AND AUD.event_time < BCK.fine_utc AND AUD.ID <= BCK.max_id
    WHERE (1=1)
    AND BCK.id_backup = @id_backup
    AND BCK.stato     = 'IN_CORSO'
);
GO
