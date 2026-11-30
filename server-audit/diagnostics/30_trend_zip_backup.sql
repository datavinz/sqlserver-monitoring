-- ============================================================
-- Script       : 30_trend_zip_backup.sql
-- Modulo       : server-audit
-- Scopo        : Per ogni zip della cartella degli archivi di backup: data, peso
--                in MB e media mobile degli ultimi sette zip.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : permesso VIEW SERVER STATE (sys.dm_os_enumerate_filesystem).
-- Effetti      : nessuno: sola lettura.
-- Note         : la data si ricava dai caratteri 7-14 del nome
--                (Audit_YYYYMMDD.zip): uno zip Audit_YYYYMMDD_prec_<id>.zip produce
--                una seconda riga con la stessa data; i nomi senza una data valida
--                sono esclusi. La media e' sugli ultimi sette zip, non sugli
--                ultimi sette giorni.
-- ============================================================

USE dbSERVER_MONITOR;
GO

WITH

FileZip AS
(
    SELECT

         nome_file       = file_or_directory_name
        ,peso_mb         = CAST(size_in_bytes / 1024.0 / 1024.0 AS NUMERIC(10, 2))
        ,data_file       =
            TRY_CONVERT(
                DATE,
                SUBSTRING(file_or_directory_name, 7, 8),  -- estrae YYYYMMDD da 'Audit_YYYYMMDD.zip'
                112
            )

    FROM sys.dm_os_enumerate_filesystem('{{DRIVE_BACKUP}}', '*.zip')
    WHERE (1=1)
    AND   is_directory = 0
)

SELECT

     data_file
    ,peso_mb
    ,media_mobile_7gg  =
        CAST(
            AVG(peso_mb) OVER (ORDER BY data_file ROWS BETWEEN 6 PRECEDING AND CURRENT ROW)
            AS NUMERIC(10, 2)
        )

FROM FileZip
WHERE (1=1)
AND   data_file IS NOT NULL
ORDER BY data_file
;
