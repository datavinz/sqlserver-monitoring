-- ============================================================
-- Script       : 42_dbo.Registra_Export_Audit_Backup.sql
-- Modulo       : server-audit
-- Scopo        : Chiamata da scripts/audit_bck_daily.bat per registrare l'esito
--                dell'export: righe esportate, codici di uscita di bcp e di rar,
--                percorso dello zip. Porta il backup da IN_CORSO a ESPORTATO
--                oppure a FALLITO.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.AUDIT_BACKUP_LOG (20_tabelle.sql).
-- Effetti      : aggiorna la riga del backup. Se l'export non e' valido solleva
--                un errore, cosi' sqlcmd -b restituisce al batch un codice di
--                uscita diverso da 0.
-- Note         : eseguita dal login bcp_audits, che ha EXECUTE sulla procedura e
--                nessun permesso sulla tabella (catena di proprieta' dello schema
--                dbo). Non invia mail: l'esito arriva con l'alert dello step 5.
--                Errori: 50011 backup non trovato, 50012 backup non IN_CORSO,
--                50013 stato cambiato durante la registrazione, 50014 export non
--                valido.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Registra_Export_Audit_Backup

     @id_backup       INT
    ,@codice_bcp      INT
    ,@righe_esportate BIGINT        = NULL
    ,@codice_rar      INT           = NULL
    ,@file_zip        NVARCHAR(260) = NULL

AS
BEGIN

    SET XACT_ABORT, NOCOUNT ON;

    DECLARE
         @stato_attuale VARCHAR(20)
        ,@righe_attese  BIGINT
        ,@stato_nuovo   VARCHAR(20)
        ,@anomalie      NVARCHAR(2000) = N''
        ,@righe_agg     INT
        ,@msg           NVARCHAR(2048)
    ;

    -- ==========================================================================
    -- 1. CONTROLLI DI AMMISSIBILITA'
    -- ==========================================================================
    SELECT

         @stato_attuale = stato
        ,@righe_attese  = righe_attese

    FROM dbo.AUDIT_BACKUP_LOG
    WHERE id_backup = @id_backup
    ;

    IF @stato_attuale IS NULL
    BEGIN
        SET @msg = N'Backup ' + ISNULL(CAST(@id_backup AS NVARCHAR(10)), N'NULL') + N' non trovato in AUDIT_BACKUP_LOG.';
        THROW 50011, @msg, 1;
    END;

    IF @stato_attuale <> 'IN_CORSO'
    BEGIN
        SET @msg = N'Backup ' + CAST(@id_backup AS NVARCHAR(10)) + N' in stato ' + @stato_attuale + N': registrazione dell''export non ammessa.';
        THROW 50012, @msg, 1;
    END;

    -- ==========================================================================
    -- 2. VALUTAZIONE DELLE CONDIZIONI DI VALIDITA' DELL'EXPORT
    -- ==========================================================================
    IF @codice_bcp IS NULL OR @codice_bcp <> 0
    BEGIN
        SET @anomalie += N'bcp terminato con codice ' + ISNULL(CAST(@codice_bcp AS NVARCHAR(10)), N'n.d.') + N'. ';
    END;

    IF @righe_esportate IS NULL
    BEGIN
        SET @anomalie += N'Numero di righe esportate non rilevato. ';
    END
    ELSE IF @righe_esportate <> @righe_attese
    BEGIN
        SET @anomalie += N'Righe esportate (' + CAST(@righe_esportate AS NVARCHAR(20))
                       + N') diverse dalle righe attese (' + CAST(@righe_attese AS NVARCHAR(20)) + N'). ';
    END;

    IF @codice_rar IS NULL OR @codice_rar <> 0
    BEGIN
        SET @anomalie += N'rar terminato con codice ' + ISNULL(CAST(@codice_rar AS NVARCHAR(10)), N'n.d.') + N'. ';
    END;

    IF @file_zip IS NULL OR LTRIM(RTRIM(@file_zip)) = N''
    BEGIN
        SET @anomalie += N'Percorso dello zip non indicato. ';
    END;

    SET @stato_nuovo = CASE WHEN @anomalie = N'' THEN 'ESPORTATO' ELSE 'FALLITO' END;

    -- ==========================================================================
    -- 3. AGGIORNAMENTO DEL BACKUP (SOLO SE ANCORA IN_CORSO)
    -- ==========================================================================
    UPDATE dbo.AUDIT_BACKUP_LOG
    SET
         righe_esportate = @righe_esportate
        ,codice_rar      = @codice_rar
        ,file_zip        = @file_zip
        ,stato           = @stato_nuovo

        ,nota =
          CASE
              WHEN @stato_nuovo = 'FALLITO' THEN N'Export non valido: ' + RTRIM(@anomalie)
              ELSE N'Export completato: ' + CAST(@righe_esportate AS NVARCHAR(20)) + N' righe.'
          END

        ,data_fine = CASE WHEN @stato_nuovo = 'FALLITO' THEN SYSDATETIME() ELSE NULL END

    WHERE (1=1)
    AND id_backup = @id_backup
    AND stato     = 'IN_CORSO'
    ;

    SET @righe_agg = @@ROWCOUNT;

    IF @righe_agg <> 1
    BEGIN
        SET @msg = N'Backup ' + CAST(@id_backup AS NVARCHAR(10)) + N': stato modificato durante la registrazione dell''export.';
        THROW 50013, @msg, 1;
    END;

    -- ==========================================================================
    -- 4. ESITO VERSO IL BATCH
    -- ==========================================================================
    SELECT

         id_backup
        ,giorno
        ,righe_attese
        ,righe_esportate
        ,codice_rar
        ,file_zip
        ,stato
        ,nota

    FROM dbo.AUDIT_BACKUP_LOG
    WHERE id_backup = @id_backup
    ;

    IF @stato_nuovo = 'FALLITO'
    BEGIN
        SET @msg = N'Backup ' + CAST(@id_backup AS NVARCHAR(10)) + N' FALLITO. ' + RTRIM(@anomalie);
        THROW 50014, @msg, 1;
    END;

END;
GO
