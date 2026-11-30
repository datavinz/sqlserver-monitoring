-- ============================================================
-- Script       : 40_zip_del_mese.sql
-- Modulo       : server-audit
-- Scopo        : Zip di un mese nella cartella degli archivi di backup: nome, peso
--                in MB e data dell'ultima modifica, in ordine di nome.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : permesso VIEW SERVER STATE (sys.dm_os_enumerate_filesystem).
-- Effetti      : nessuno: sola lettura.
-- Note         : il mese e' scritto nel filtro del nome ('Audit_202607*.zip'):
--                prima dell'esecuzione si sostituisce con il mese da controllare
--                (YYYYMM). Gli zip Audit_YYYYMMDD_prec_<id>.zip rientrano nel
--                filtro.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SELECT

     nome_file  = file_or_directory_name
    ,peso_mb    = CAST(size_in_bytes / 1024.0 / 1024.0 AS NUMERIC(10, 2))
    ,modifica   = last_write_time

FROM sys.dm_os_enumerate_filesystem('{{DRIVE_BACKUP}}', 'Audit_202607*.zip')
WHERE (1=1)
AND   is_directory = 0
ORDER BY file_or_directory_name
;
