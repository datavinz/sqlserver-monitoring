-- ============================================================
-- Script       : 40_dbo.Alert_storage.sql
-- Modulo       : baseline
-- Scopo        : Controlla lo spazio occupato del volume D e invia una mail di
--                allarme se supera la soglia di sicurezza (3000 GB).
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : profilo di Database Mail.
-- Effetti      : invia una mail solo se la soglia e' superata.
-- Note         : eseguita ogni 5 minuti dal job ALERT_STORAGE.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE [dbo].[Alert_storage]
AS
BEGIN

    DECLARE @totale_gb   DECIMAL(18, 2);
    DECLARE @libero_gb   DECIMAL(18, 2);
    DECLARE @occupato_gb DECIMAL(18, 2);
    DECLARE @soglia_gb   DECIMAL(18, 2) = 3000;
    DECLARE @body        NVARCHAR(4000);

    SELECT TOP 1

         @totale_gb   = CAST(vs.total_bytes / 1073741824.0 AS DECIMAL(18, 2))
        ,@libero_gb   = CAST(vs.available_bytes / 1073741824.0 AS DECIMAL(18, 2))
        ,@occupato_gb = CAST((vs.total_bytes - vs.available_bytes) / 1073741824.0 AS DECIMAL(18, 2))

    FROM sys.master_files AS MF
    CROSS APPLY sys.dm_os_volume_stats(MF.database_id, MF.file_id) AS vs
    WHERE LEFT(vs.volume_mount_point, 1) = 'D'
    ;

    IF @occupato_gb > @soglia_gb
    BEGIN

        SET @body =
            'ALERT STORAGE - Volume D' + CHAR(13) + CHAR(10)
            + CHAR(13) + CHAR(10)
            + 'Oltrepassata la soglia di sicurezza di '
            + CAST(@soglia_gb AS VARCHAR(20)) + ' GB.' + CHAR(13) + CHAR(10)
            + CHAR(13) + CHAR(10)
            + 'Totale disco : ' + CAST(@totale_gb AS VARCHAR(20))   + ' GB' + CHAR(13) + CHAR(10)
            + 'Occupato     : ' + CAST(@occupato_gb AS VARCHAR(20)) + ' GB' + CHAR(13) + CHAR(10)
            + 'Libero       : ' + CAST(@libero_gb AS VARCHAR(20))   + ' GB' + CHAR(13) + CHAR(10)
            + 'Soglia       : ' + CAST(@soglia_gb AS VARCHAR(20))   + ' GB'
        ;

        EXEC msdb.dbo.sp_send_dbmail
            @profile_name = '{{PROFILO_MAIL}}'
           ,@recipients   = '{{EMAIL_UTENTE_2}}; {{EMAIL_UTENTE}}; {{EMAIL_NOTIFICHE}}'
           ,@body         = @body
           ,@subject      = 'ALERT STORAGE'
        ;

    END

END
;
GO
