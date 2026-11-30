-- ============================================================
-- Script       : 43_dbo.Chiudi_Audit_Backup.sql
-- Modulo       : server-audit
-- Scopo        : Step 4 del job AUDIT_BCK_DAILY. Verifica l'export (righe, codice
--                di rar, zip esistente, righe ancora in tabella), poi in un'unica
--                transazione cancella da dbo.AUDITS le righe esportate e porta il
--                backup a COMPLETATO.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : tabelle del modulo (20_tabelle.sql); esecuzione come sysadmin
--                (master.dbo.xp_fileexist).
-- Effetti      : cancella righe da dbo.AUDITS e aggiorna il backup. Se una
--                verifica non passa: backup FALLITO con nota, nessuna
--                cancellazione, errore. Con @simulazione = 1 restituisce l'esito
--                delle verifiche senza cancellare ne' aggiornare.
-- Note         : insieme alle righe dell'intervallo cancella quelle anteriori a
--                inizio_utc: eventi gia' salvati da un backup precedente e
--                riletti dal trasferimento (nel codice, la sigla P3). Non invia
--                mail. Errori: 50021 export non registrato, 50022 righe esportate
--                diverse, 50023 codice di rar, 50024 zip non trovato, 50025 righe
--                in tabella diverse, 50026 righe cancellate diverse o stato
--                cambiato.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Chiudi_Audit_Backup

     @simulazione BIT = 0

AS
BEGIN

    SET XACT_ABORT, NOCOUNT ON;

    DECLARE
         @id_backup       INT
        ,@giorno          DATE
        ,@stato           VARCHAR(20)
        ,@inizio_utc      DATETIME2(7)
        ,@fine_utc        DATETIME2(7)
        ,@max_id          BIGINT
        ,@righe_attese    BIGINT
        ,@righe_esportate BIGINT
        ,@codice_rar      INT
        ,@file_zip        NVARCHAR(260)
        ,@zip_esiste      INT            = 0
        ,@righe_in_tab    BIGINT
        ,@righe_rilette   BIGINT
        ,@righe_previste  BIGINT
        ,@righe_cancellate BIGINT
        ,@errnr           INT
        ,@msg             NVARCHAR(2048)
    ;

    -- ==========================================================================
    -- 1. IL BACKUP APERTO (IN_CORSO O ESPORTATO): SENZA, NESSUNA AZIONE
    -- ==========================================================================
    SELECT TOP (1)

         @id_backup       = id_backup
        ,@giorno          = giorno
        ,@stato           = stato
        ,@inizio_utc      = inizio_utc
        ,@fine_utc        = fine_utc
        ,@max_id          = max_id
        ,@righe_attese    = righe_attese
        ,@righe_esportate = righe_esportate
        ,@codice_rar      = codice_rar
        ,@file_zip        = file_zip

    FROM dbo.AUDIT_BACKUP_LOG
    WHERE stato IN ('IN_CORSO', 'ESPORTATO')
    ORDER BY id_backup DESC
    ;

    IF @id_backup IS NULL
    BEGIN

        SELECT

             esito = N'NESSUNA AZIONE: nessun backup aperto'
            ,modalita = CASE WHEN @simulazione = 1 THEN N'SIMULAZIONE' ELSE N'ESECUZIONE' END

        ;

        RETURN 0;

    END;

    -- ==========================================================================
    -- 2. VERIFICHE: OGNI SCARTO FERMA TUTTO SENZA CANCELLARE
    -- ==========================================================================
    SET @errnr = 0;

    IF @stato = 'IN_CORSO'
    BEGIN
        SET @errnr = 50021;
        SET @msg   = N'Export non registrato dal batch: il backup e'' ancora IN_CORSO.';
    END;

    IF @errnr = 0 AND (@righe_esportate IS NULL OR @righe_esportate <> @righe_attese)
    BEGIN
        SET @errnr = 50022;
        SET @msg   = N'Righe esportate (' + ISNULL(CAST(@righe_esportate AS NVARCHAR(20)), N'n.d.')
                   + N') diverse dalle righe attese (' + CAST(@righe_attese AS NVARCHAR(20)) + N').';
    END;

    IF @errnr = 0 AND (@codice_rar IS NULL OR @codice_rar <> 0)
    BEGIN
        SET @errnr = 50023;
        SET @msg   = N'rar terminato con codice ' + ISNULL(CAST(@codice_rar AS NVARCHAR(10)), N'n.d.') + N'.';
    END;

    IF @errnr = 0
    BEGIN

        IF @file_zip IS NOT NULL AND LTRIM(RTRIM(@file_zip)) <> N''
        BEGIN
            EXEC master.dbo.xp_fileexist @file_zip, @zip_esiste OUTPUT;
        END;

        IF ISNULL(@zip_esiste, 0) <> 1
        BEGIN
            SET @errnr = 50024;
            SET @msg   = N'Zip non trovato: ' + ISNULL(@file_zip, N'(percorso non indicato)') + N'.';
        END;

    END;

    -- le righe dell'intervallo devono essere ancora tutte in tabella
    SELECT @righe_in_tab = COUNT_BIG(*)
    FROM dbo.AUDITS
    WHERE (1=1)
    AND event_time >= @inizio_utc
    AND event_time <  @fine_utc
    AND ID         <= @max_id
    ;

    IF @errnr = 0 AND @righe_in_tab <> @righe_attese
    BEGIN
        SET @errnr = 50025;
        SET @msg   = N'Righe nell''intervallo (' + CAST(@righe_in_tab AS NVARCHAR(20))
                   + N') diverse dalle righe attese (' + CAST(@righe_attese AS NVARCHAR(20)) + N').';
    END;

    -- le righe anteriori a inizio_utc: gia' esportate dal backup precedente e rilette (P3)
    SELECT @righe_rilette = COUNT_BIG(*)
    FROM dbo.AUDITS
    WHERE (1=1)
    AND event_time < @inizio_utc
    AND ID         <= @max_id
    ;

    SET @righe_previste = @righe_attese + @righe_rilette;

    -- ==========================================================================
    -- 3. SIMULAZIONE: SOLO L'ESITO DELLE VERIFICHE E I CONTEGGI
    -- ==========================================================================
    IF @simulazione = 1
    BEGIN

        SELECT

             modalita           = N'SIMULAZIONE'
            ,id_backup          = @id_backup
            ,giorno             = @giorno
            ,stato              = @stato
            ,esito              = CASE WHEN @errnr = 0 THEN N'COMPLETEREBBE' ELSE N'FALLIREBBE' END
            ,errore             = CASE WHEN @errnr = 0 THEN NULL ELSE @errnr END
            ,motivo             = @msg
            ,righe_attese       = @righe_attese
            ,righe_esportate    = @righe_esportate
            ,righe_in_tabella   = @righe_in_tab
            ,righe_rilette      = @righe_rilette
            ,righe_da_cancellare = @righe_previste
            ,codice_rar         = @codice_rar
            ,zip_esiste         = @zip_esiste
            ,file_zip           = @file_zip

        ;

        RETURN 0;

    END;

    -- ==========================================================================
    -- 4. VERIFICA NON PASSATA: FALLITO CON NOTA, NESSUNA CANCELLAZIONE, ERRORE
    -- ==========================================================================
    IF @errnr <> 0
    BEGIN

        UPDATE dbo.AUDIT_BACKUP_LOG
        SET
             stato     = 'FALLITO'
            ,nota      = CONCAT(ISNULL(nota + N' | ', N''), N'Chiusura rifiutata: ', @msg)
            ,data_fine = SYSDATETIME()
        WHERE (1=1)
        AND id_backup = @id_backup
        AND stato     IN ('IN_CORSO', 'ESPORTATO')
        ;

        SET @msg = N'Backup ' + CAST(@id_backup AS NVARCHAR(10)) + N' FALLITO. ' + @msg;
        THROW @errnr, @msg, 1;

    END;

    -- ==========================================================================
    -- 5. CANCELLAZIONE VERIFICATA IN UN'UNICA TRANSAZIONE E CHIUSURA
    -- ==========================================================================
    BEGIN TRY

        BEGIN TRANSACTION;

            DELETE FROM dbo.AUDITS
            WHERE (1=1)
            AND event_time < @fine_utc
            AND ID         <= @max_id
            ;

            SET @righe_cancellate = @@ROWCOUNT;

            IF @righe_cancellate <> @righe_previste
            BEGIN
                SET @msg = N'Righe cancellate (' + CAST(@righe_cancellate AS NVARCHAR(20))
                         + N') diverse dalle previste (' + CAST(@righe_previste AS NVARCHAR(20)) + N'): transazione annullata.';
                THROW 50026, @msg, 1;
            END;

            UPDATE dbo.AUDIT_BACKUP_LOG
            SET
                 righe_eliminate         = @righe_cancellate
                ,righe_rilette_eliminate = @righe_rilette
                ,stato                   = 'COMPLETATO'
                ,nota                    = CONCAT(ISNULL(nota + N' | ', N''), N'Chiusura completata: ', CAST(@righe_cancellate AS NVARCHAR(20)), N' righe cancellate.')
                ,data_fine               = SYSDATETIME()
            WHERE (1=1)
            AND id_backup = @id_backup
            AND stato     = 'ESPORTATO'
            ;

            IF @@ROWCOUNT <> 1
            BEGIN
                SET @msg = N'Backup ' + CAST(@id_backup AS NVARCHAR(10)) + N': stato modificato durante la chiusura; transazione annullata.';
                THROW 50026, @msg, 1;
            END;

        COMMIT TRANSACTION;

    END TRY
    BEGIN CATCH

        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;

        SET @errnr = ERROR_NUMBER();
        SET @msg   = ERROR_MESSAGE();

        -- il FALLITO si registra fuori dalla transazione annullata: nulla e' stato cancellato
        UPDATE dbo.AUDIT_BACKUP_LOG
        SET
             stato     = 'FALLITO'
            ,nota      = CONCAT(ISNULL(nota + N' | ', N''), N'Chiusura fallita: ', LEFT(@msg, 1500))
            ,data_fine = SYSDATETIME()
        WHERE (1=1)
        AND id_backup = @id_backup
        AND stato     = 'ESPORTATO'
        ;

        THROW;

    END CATCH;

    -- ==========================================================================
    -- 6. ESITO
    -- ==========================================================================
    SELECT

         id_backup
        ,giorno
        ,stato
        ,righe_attese
        ,righe_esportate
        ,righe_eliminate
        ,righe_rilette_eliminate
        ,file_zip
        ,nota
        ,data_fine

    FROM dbo.AUDIT_BACKUP_LOG
    WHERE id_backup = @id_backup
    ;

END;
GO
