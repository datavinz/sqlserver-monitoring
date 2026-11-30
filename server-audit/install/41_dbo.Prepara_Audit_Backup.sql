-- ============================================================
-- Script       : 41_dbo.Prepara_Audit_Backup.sql
-- Modulo       : server-audit
-- Scopo        : Step 2 del job AUDIT_BCK_DAILY. Calcola l'intervallo UTC del
--                backup (dal watermark alla mezzanotte locale successiva al
--                giorno), attende la fine di un giro di AUDIT_TRASFERIMENTO,
--                verifica che i dati siano completi e apre il backup in
--                dbo.AUDIT_BACKUP_LOG con stato IN_CORSO.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : tabelle del modulo (20_tabelle.sql); lettura di msdb; profilo
--                di Database Mail.
-- Effetti      : chiude come FALLITO i backup rimasti IN_CORSO o ESPORTATO e
--                inserisce il nuovo backup. In caso di errore: backup registrato
--                come FALLITO (se l'intervallo e' stato calcolato), mail di
--                errore, rilancio dell'errore. Con @simulazione = 1 restituisce i
--                calcoli senza scrivere ne' inviare mail.
-- Note         : parametri @giorno (predefinito: ieri), @simulazione,
--                @attesa_max_sec, @margine_completezza_sec, @destinatari; gli
--                altri servono solo al testo della mail. Errori: 50001 giorno non
--                concluso, 50002 trasferimento ancora in esecuzione, 50003 dati
--                non completi.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Prepara_Audit_Backup

     @giorno                  DATE          = NULL
    ,@simulazione             BIT           = 0
    ,@attesa_max_sec          INT           = 600
    ,@margine_completezza_sec INT           = 60
    ,@destinatari             NVARCHAR(500) = N'{{EMAIL_UTENTE}}; {{EMAIL_UTENTE_2}}'
    ,@NomeObject              NVARCHAR(128) = N'Procedura: Prepara_Audit_Backup | Database: dbSERVER_MONITOR'
    ,@P_Subject               NVARCHAR(255) = N'FAILED: JOB [AUDIT_BCK_DAILY] STEP [2]'
    ,@Istanza                 NVARCHAR(128) = N'{{ISTANZA_PRINCIPALE}}'
    ,@Passaggio               NVARCHAR(128) = N'Exec_Sp_Prepara_Audit_Backup'

AS
BEGIN

    SET XACT_ABORT, NOCOUNT ON;

    DECLARE
         @oggi_locale    DATE           = CAST(SYSDATETIME() AS DATE)
        ,@fine_utc       DATETIME2(7)
        ,@inizio_utc     DATETIME2(7)
        ,@ultimo_giorno  DATE
        ,@max_event_time DATETIME2(7)
        ,@max_id         BIGINT
        ,@righe_attese   BIGINT
        ,@in_esecuzione  INT            = 1
        ,@attesa_sec     INT            = 0
        ,@id_backup      INT
        ,@msg            NVARCHAR(2048)
    ;

    BEGIN TRY

        -- ==========================================================================
        -- 1. GIORNO DI RIFERIMENTO (DEFAULT: IERI IN ORA LOCALE)
        -- ==========================================================================
        SET @giorno = ISNULL(@giorno, DATEADD(DAY, -1, @oggi_locale));

        IF @giorno >= @oggi_locale
        BEGIN
            SET @msg = N'Il giorno richiesto (' + CONVERT(NVARCHAR(10), @giorno, 23) + N') non e'' ancora concluso.';
            THROW 50001, @msg, 1;
        END;

        -- ==========================================================================
        -- 2. LIMITE SUPERIORE: MEZZANOTTE LOCALE SUCCESSIVA AL GIORNO, IN UTC
        -- ==========================================================================
        SET @fine_utc = CAST(CAST(DATEADD(DAY, 1, @giorno) AS DATETIME2(7)) AT TIME ZONE 'W. Europe Standard Time' AT TIME ZONE 'UTC' AS DATETIME2(7));

        -- ==========================================================================
        -- 3. WATERMARK: FINE DELL'ULTIMO BACKUP COMPLETATO
        -- ==========================================================================
        SELECT TOP (1)

             @inizio_utc    = fine_utc
            ,@ultimo_giorno = giorno

        FROM dbo.AUDIT_BACKUP_LOG
        WHERE stato = 'COMPLETATO'
        ORDER BY fine_utc DESC
        ;

        IF @ultimo_giorno >= @giorno
        BEGIN

            SELECT

                 esito                    = N'NESSUNA AZIONE: giorno gia'' completato'
                ,giorno                   = @giorno
                ,ultimo_giorno_completato = @ultimo_giorno

            ;

            RETURN 0;

        END;

        IF @inizio_utc IS NULL
        BEGIN
            SET @inizio_utc = CAST(CAST(@giorno AS DATETIME2(7)) AT TIME ZONE 'W. Europe Standard Time' AT TIME ZONE 'UTC' AS DATETIME2(7));
        END;

        -- ==========================================================================
        -- 4. ATTESA FINE DI UN EVENTUALE GIRO DI AUDIT_TRASFERIMENTO
        -- ==========================================================================
        WHILE 1 = 1
        BEGIN

            SELECT @in_esecuzione = COUNT(*)
            FROM msdb.dbo.sysjobactivity AS ACT
            INNER JOIN msdb.dbo.sysjobs  AS JOB
            ON ACT.job_id = JOB.job_id
            WHERE (1=1)
            AND JOB.name                 = N'AUDIT_TRASFERIMENTO'
            AND ACT.session_id           = (SELECT MAX(session_id) FROM msdb.dbo.syssessions)
            AND ACT.start_execution_date IS NOT NULL
            AND ACT.stop_execution_date  IS NULL
            ;

            IF @in_esecuzione = 0 BREAK;

            IF @attesa_sec >= @attesa_max_sec
            BEGIN
                SET @msg = N'AUDIT_TRASFERIMENTO ancora in esecuzione dopo ' + CAST(@attesa_sec AS NVARCHAR(10)) + N' secondi di attesa.';
                THROW 50002, @msg, 1;
            END;

            WAITFOR DELAY '00:00:10';
            SET @attesa_sec += 10;

        END;

        -- ==========================================================================
        -- 5. COMPLETEZZA DEI DATI E CONTEGGI
        -- ==========================================================================
        SELECT

             @max_event_time = MAX(event_time)
            ,@max_id         = MAX(ID)

        FROM dbo.AUDITS
        ;

        IF @max_event_time IS NULL OR @max_event_time < DATEADD(SECOND, @margine_completezza_sec, @fine_utc)
        BEGIN
            SET @msg = N'Dati non completi: ultimo evento in AUDITS '
                     + ISNULL(CONVERT(NVARCHAR(27), @max_event_time, 121), N'assente')
                     + N' UTC, richiesto almeno '
                     + CONVERT(NVARCHAR(27), DATEADD(SECOND, @margine_completezza_sec, @fine_utc), 121)
                     + N' UTC.';
            THROW 50003, @msg, 1;
        END;

        SELECT @righe_attese = COUNT_BIG(*)
        FROM dbo.AUDITS
        WHERE (1=1)
        AND event_time >= @inizio_utc
        AND event_time <  @fine_utc
        AND ID         <= @max_id
        ;

        -- ==========================================================================
        -- 6. MODALITA' SIMULAZIONE: SOLO RESTITUZIONE DEI VALORI CALCOLATI
        -- ==========================================================================
        IF @simulazione = 1
        BEGIN

            SELECT

                 modalita                 = N'SIMULAZIONE'
                ,giorno                   = @giorno
                ,inizio_utc               = @inizio_utc
                ,fine_utc                 = @fine_utc
                ,inizio_locale            = CAST(@inizio_utc AT TIME ZONE 'UTC' AT TIME ZONE 'W. Europe Standard Time' AS DATETIME2(0))
                ,fine_locale              = CAST(@fine_utc   AT TIME ZONE 'UTC' AT TIME ZONE 'W. Europe Standard Time' AS DATETIME2(0))
                ,ore_intervallo           = DATEDIFF(MINUTE, @inizio_utc, @fine_utc) / 60.0
                ,max_id                   = @max_id
                ,max_event_time           = @max_event_time
                ,righe_attese             = @righe_attese
                ,ultimo_giorno_completato = @ultimo_giorno
                ,attesa_trasferimento_sec = @attesa_sec

            ;

            RETURN 0;

        END;

        -- ==========================================================================
        -- 7. CHIUSURA DEI BACKUP RIMASTI APERTI E APERTURA DEL NUOVO BACKUP
        -- ==========================================================================
        BEGIN TRANSACTION;

            UPDATE dbo.AUDIT_BACKUP_LOG
            SET
                 stato     = 'FALLITO'
                ,nota      = CONCAT(ISNULL(nota + N' | ', N''), N'Backup rimasto aperto, chiuso dalla preparazione del ', CONVERT(NVARCHAR(19), SYSDATETIME(), 120), N'. Intervallo ricoperto dal backup successivo.')
                ,data_fine = SYSDATETIME()
            WHERE stato IN ('IN_CORSO', 'ESPORTATO')
            ;

            INSERT INTO dbo.AUDIT_BACKUP_LOG
                (giorno, inizio_utc, fine_utc, max_id, righe_attese, stato)
            VALUES
                (@giorno, @inizio_utc, @fine_utc, @max_id, @righe_attese, 'IN_CORSO')
            ;

            SET @id_backup = CAST(SCOPE_IDENTITY() AS INT);

        COMMIT TRANSACTION;

        SELECT

             id_backup
            ,giorno
            ,inizio_utc
            ,fine_utc
            ,max_id
            ,righe_attese
            ,stato

        FROM dbo.AUDIT_BACKUP_LOG
        WHERE id_backup = @id_backup
        ;

    END TRY

    -- ==============================================================================
    -- CATCH: REGISTRAZIONE DEL FALLIMENTO, ALERT E RILANCIO DELL'ERRORE
    -- ==============================================================================
    BEGIN CATCH

        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;

        DECLARE
             @errmsg  NVARCHAR(4000) = ERROR_MESSAGE()
            ,@errnr   INT            = ERROR_NUMBER()
            ,@errproc SYSNAME        = ERROR_PROCEDURE()
            ,@errline INT            = ERROR_LINE()
            ,@DT      NVARCHAR(19)   = CONVERT(NVARCHAR(19), SYSDATETIME(), 120)
            ,@P_Body  NVARCHAR(MAX)
        ;

        -- Registrazione del backup FALLITO (solo se l'intervallo e' stato calcolato)
        IF @simulazione = 0 AND @inizio_utc IS NOT NULL AND @fine_utc > @inizio_utc
        BEGIN
            BEGIN TRY

                INSERT INTO dbo.AUDIT_BACKUP_LOG
                    (giorno, inizio_utc, fine_utc, max_id, righe_attese, stato, nota, data_fine)
                VALUES
                    (@giorno, @inizio_utc, @fine_utc, ISNULL(@max_id, 0), ISNULL(@righe_attese, 0), 'FALLITO', LEFT(@errmsg, 4000), SYSDATETIME())
                ;

            END TRY
            BEGIN CATCH
                -- Registrazione non riuscita: l'errore originale viene comunque notificato e rilanciato
            END CATCH;
        END;

        -- Compilazione messaggio di errore
        IF @errmsg NOT LIKE '*%'
        BEGIN
            SET @errmsg = N'* ' + COALESCE(QUOTENAME(@errproc), N'<dynamic SQL>')
                        + N', Line ' + LTRIM(STR(@errline))
                        + N'. Error_nr. ' + LTRIM(STR(@errnr))
                        + N': ' + @errmsg;
        END;

        -- Invio alert (non in simulazione)
        IF @simulazione = 0
        BEGIN

            SET @P_Body =
                  N'Riscontrato un errore nel processo.'  + CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10)
                + N'Nome Object: '   + @NomeObject        + CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10)
                + N'Data e Ora dell''Errore: ' + @DT      + CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10)
                + N'Passaggio Job: ' + @Passaggio         + CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10)
                + N'Istanza: '       + @Istanza           + CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10)
                + N'Giorno: '        + ISNULL(CONVERT(NVARCHAR(10), @giorno, 23), N'n.d.') + CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10)
                + @errmsg
            ;

            BEGIN TRY

                EXEC msdb.dbo.sp_send_dbmail
                     @profile_name = N'{{PROFILO_MAIL}}'
                    ,@recipients   = @destinatari
                    ,@subject      = @P_Subject
                    ,@body         = @P_Body
                ;

            END TRY
            BEGIN CATCH
                -- Mail non inviata: l'errore originale viene comunque rilanciato
            END CATCH;

        END;

        THROW;

    END CATCH;

END;
GO
