-- ============================================================
-- Script       : 20_spazio_file_audit.sql
-- Modulo       : server-audit
-- Scopo        : Spazio occupato dai file del modulo: per la cartella dei file
--                .sqlaudit e per quella degli archivi di backup, per estensione,
--                numero di file, peso in GB, file piu' vecchio e piu' recente.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : permesso VIEW SERVER STATE (sys.dm_os_enumerate_filesystem).
-- Effetti      : nessuno: sola lettura.
-- Note         : l'estensione e' presa dagli ultimi 4 caratteri del nome: i file
--                .sqlaudit compaiono come "udit".
-- ============================================================

USE dbSERVER_MONITOR;
GO

WITH
A AS
( -- ENUMERAZIONE FILE DA TUTTE LE CARTELLE AUDIT

    SELECT
         cartella        = '{{DRIVE_AUDIT}}'
        ,nome_file       = file_or_directory_name
        ,dimensione_byte = size_in_bytes
        ,ultima_modifica = last_write_time
    FROM sys.dm_os_enumerate_filesystem('{{DRIVE_AUDIT}}', '*')
    WHERE (1=1)
    AND   is_directory = 0

    UNION ALL

    SELECT
         cartella        = '{{DRIVE_BACKUP}}'
        ,nome_file       = file_or_directory_name
        ,dimensione_byte = size_in_bytes
        ,ultima_modifica = last_write_time
    FROM sys.dm_os_enumerate_filesystem('{{DRIVE_BACKUP}}', '*')
    WHERE (1=1)
    AND   is_directory = 0
)

SELECT

     cartella        = cartella
    ,tipo_estensione = RIGHT(nome_file, 4)
    ,numero_file     = COUNT(*)
    ,peso_totale_gb  = CAST(SUM(dimensione_byte) / 1024.0 / 1024.0 / 1024.0 AS NUMERIC(18, 2))
    ,piu_vecchio     = MIN(ultima_modifica)
    ,piu_recente     = MAX(ultima_modifica)

FROM A
GROUP BY cartella, RIGHT(nome_file, 4)
ORDER BY cartella, peso_totale_gb DESC
;
