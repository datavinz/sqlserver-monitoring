-- ============================================================
-- Script       : 30_dbo.Extract_Use_Disks.sql
-- Modulo       : baseline
-- Scopo        : Rileva spazio libero, usato e totale dei volumi C, D, E, S del
--                server con un comando PowerShell eseguito da xp_cmdshell e lo
--                storicizza in dbo.DISK_USAGE_LOG.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.DISK_USAGE_LOG (10_tabelle.sql); PowerShell sul server;
--                permessi per sp_configure e xp_cmdshell.
-- Effetti      : se xp_cmdshell e' disattivato lo abilita (con show advanced
--                options), esegue il comando e riporta le due opzioni al valore
--                di partenza, anche in caso di errore; un errore arriva poi al
--                chiamante. Inserisce una riga per volume.
-- Note         : eseguita dal job DISK_USAGE_MONITOR.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE [dbo].[Extract_Use_Disks]
AS
BEGIN
    SET NOCOUNT ON;

    -- Valori di partenza delle due opzioni: alla fine si ripristinano questi,
    -- anche in caso di errore, invece di riportarle sempre a 0
    DECLARE
         @advanced_iniziale INT = (SELECT CAST(value_in_use AS INT) FROM sys.configurations WHERE name = N'show advanced options')
        ,@cmdshell_iniziale INT = (SELECT CAST(value_in_use AS INT) FROM sys.configurations WHERE name = N'xp_cmdshell');

    BEGIN TRY

        IF @cmdshell_iniziale = 0
        BEGIN
            EXEC sp_configure 'show advanced options', 1;
            RECONFIGURE;

            EXEC sp_configure 'xp_cmdshell', 1;
            RECONFIGURE;
        END;

        DECLARE @ComandoPowerShell VARCHAR(8000) =
        'powershell -NoProfile -ExecutionPolicy Bypass -Command "'
        + 'Get-PSDrive -PSProvider FileSystem '
        + '| Where-Object { $_.Name -in ''C'',''D'',''E'',''S'' } '
        + '| ForEach-Object { ''{0}|{1}|{2}'' -f $_.Name, $_.Free, $_.Used }'
        + '"';

        CREATE TABLE #OutputCmdShell (
            Riga NVARCHAR(4000) NULL
        );

        INSERT INTO #OutputCmdShell (Riga)
        EXEC xp_cmdshell @ComandoPowerShell;

        DELETE FROM #OutputCmdShell
        WHERE Riga IS NULL
           OR LTRIM(RTRIM(Riga)) = '';

        CREATE TABLE #Volumi (
             Volume     VARCHAR(10)    NOT NULL
            ,Free_GB    DECIMAL(18,2)  NOT NULL
            ,Used_GB    DECIMAL(18,2)  NOT NULL
            ,Totale_GB  DECIMAL(18,2)  NOT NULL
        );

        INSERT INTO #Volumi (Volume, Free_GB, Used_GB, Totale_GB)
        SELECT
             PARSENAME(REPLACE(o.Riga, '|', '.'), 3)
            ,CAST(TRY_CONVERT(BIGINT, PARSENAME(REPLACE(o.Riga, '|', '.'), 2)) / 1073741824.0 AS DECIMAL(18,2))
            ,CAST(TRY_CONVERT(BIGINT, PARSENAME(REPLACE(o.Riga, '|', '.'), 1)) / 1073741824.0 AS DECIMAL(18,2))
            ,CAST(
                (
                    TRY_CONVERT(BIGINT, PARSENAME(REPLACE(o.Riga, '|', '.'), 2))
                  + TRY_CONVERT(BIGINT, PARSENAME(REPLACE(o.Riga, '|', '.'), 1))
                ) / 1073741824.0
             AS DECIMAL(18,2))
        FROM #OutputCmdShell o
        WHERE TRY_CONVERT(BIGINT, PARSENAME(REPLACE(o.Riga, '|', '.'), 2)) IS NOT NULL
          AND TRY_CONVERT(BIGINT, PARSENAME(REPLACE(o.Riga, '|', '.'), 1)) IS NOT NULL;

        INSERT INTO dbSERVER_MONITOR.dbo.DISK_USAGE_LOG
            (snapshot_time, volume, free_gb, used_gb, totale_gb, percent_used, utilizzo)
        SELECT
             SYSDATETIME()
            ,Volume
            ,Free_GB
            ,Used_GB
            ,Totale_GB
            ,CAST((Used_GB / NULLIF(Totale_GB, 0)) * 100 AS SMALLINT)
            ,CASE Volume
                WHEN 'D' THEN 'DATI_ISTANZA'
                WHEN 'S' THEN 'AUDIT'
                WHEN 'E' THEN 'TEMPDB'
                WHEN 'C' THEN 'SISTEMA'
             END
        FROM #Volumi;

        DROP TABLE #Volumi;
        DROP TABLE #OutputCmdShell;

        IF @cmdshell_iniziale = 0
        BEGIN
            EXEC sp_configure 'xp_cmdshell', 0;
            RECONFIGURE;
        END;

        IF @advanced_iniziale = 0
        BEGIN
            EXEC sp_configure 'show advanced options', 0;
            RECONFIGURE;
        END;

    END TRY
    BEGIN CATCH

        -- Ripristino anche in caso di errore; un errore qui non nasconde quello originale
        BEGIN TRY
            IF @cmdshell_iniziale = 0
            BEGIN
                EXEC sp_configure 'xp_cmdshell', 0;
                RECONFIGURE;
            END;

            IF @advanced_iniziale = 0
            BEGIN
                EXEC sp_configure 'show advanced options', 0;
                RECONFIGURE;
            END;
        END TRY
        BEGIN CATCH
            -- errore del ripristino ignorato: si rilancia quello originale
        END CATCH;

        THROW;

    END CATCH;
END;
GO
