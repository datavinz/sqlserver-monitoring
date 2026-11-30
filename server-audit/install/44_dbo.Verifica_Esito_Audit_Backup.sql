-- ============================================================
-- Script       : 44_dbo.Verifica_Esito_Audit_Backup.sql
-- Modulo       : server-audit
-- Scopo        : Step 5 del job AUDIT_BCK_DAILY, dopo la riabilitazione del
--                trasferimento. Verifica che l'ultimo backup COMPLETATO copra il
--                giorno atteso (predefinito: ieri); se no, invia l'alert con il
--                dettaglio dell'ultimo backup registrato e solleva un errore,
--                cosi' il job termina in errore.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.AUDIT_BACKUP_LOG (20_tabelle.sql); profilo di Database Mail.
-- Effetti      : nessuna scrittura; mail di alert se il backup manca. Con
--                @simulazione = 1 restituisce l'esito senza mail ne' errore.
-- Note         : l'invio della mail non blocca: se fallisce, l'errore 50031
--                (backup del giorno non completato) viene sollevato comunque.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Verifica_Esito_Audit_Backup

     @giorno      DATE          = NULL
    ,@simulazione BIT           = 0
    ,@destinatari NVARCHAR(500) = N'{{EMAIL_UTENTE}}; {{EMAIL_UTENTE_2}}'
    ,@NomeObject  NVARCHAR(128) = N'Procedura: Verifica_Esito_Audit_Backup | Database: dbSERVER_MONITOR'
    ,@P_Subject   NVARCHAR(255) = N'FAILED: JOB [AUDIT_BCK_DAILY] - Backup audit non completato'
    ,@Istanza     NVARCHAR(128) = N'{{ISTANZA_PRINCIPALE}}'
    ,@Passaggio   NVARCHAR(128) = N'Exec_Sp_Abilita_Job_e_Verifica_Esito'

AS
BEGIN

    SET NOCOUNT ON;

    DECLARE
         @oggi_locale       DATE           = CAST(SYSDATETIME() AS DATE)
        ,@ultimo_completato DATE
        ,@id_backup         INT
        ,@giorno_registrato DATE
        ,@stato             VARCHAR(20)
        ,@nota              NVARCHAR(4000)
        ,@data_fine         DATETIME2(0)
        ,@msg               NVARCHAR(2048)
        ,@DT                NVARCHAR(19)   = CONVERT(NVARCHAR(19), SYSDATETIME(), 120)
        ,@P_Body            NVARCHAR(MAX)
    ;

    -- ==========================================================================
    -- 1. GIORNO ATTESO (DEFAULT: IERI IN ORA LOCALE) E ULTIMO GIORNO COMPLETATO
    -- ==========================================================================
    SET @giorno = ISNULL(@giorno, DATEADD(DAY, -1, @oggi_locale));

    SELECT @ultimo_completato = MAX(giorno)
    FROM dbo.AUDIT_BACKUP_LOG
    WHERE stato = 'COMPLETATO' 
    ;

    IF @ultimo_completato IS NOT NULL AND @ultimo_completato >= @giorno
    BEGIN

        SELECT

             esito                    = N'OK'
            ,giorno_atteso            = @giorno
            ,ultimo_giorno_completato = @ultimo_completato

        ;

        RETURN 0;

    END;

    -- ==========================================================================
    -- 2. L'ULTIMO BACKUP REGISTRATO, QUALUNQUE SIA LO STATO: DETTAGLIO DELL'ALERT
    -- ==========================================================================
    SELECT TOP (1)

         @id_backup         = id_backup
        ,@giorno_registrato = giorno
        ,@stato             = stato
        ,@nota              = nota
        ,@data_fine         = data_fine

    FROM dbo.AUDIT_BACKUP_LOG
    ORDER BY id_backup DESC
    ;

    SET @msg = N'Backup audit non completato per il giorno ' + CONVERT(NVARCHAR(10), @giorno, 23)
             + N'. Ultimo giorno completato: ' + ISNULL(CONVERT(NVARCHAR(10), @ultimo_completato, 23), N'nessuno')
             + N'. Ultimo backup registrato: '
             + CASE
                   WHEN @id_backup IS NULL THEN N'nessuno'
                   ELSE N'id ' + CAST(@id_backup AS NVARCHAR(10))
                      + N', giorno ' + CONVERT(NVARCHAR(10), @giorno_registrato, 23)
                      + N', stato ' + @stato
                      + N', chiuso il ' + ISNULL(CONVERT(NVARCHAR(19), @data_fine, 120), N'-')
                      + N', nota: ' + LEFT(ISNULL(@nota, N'-'), 1500)
               END
             + N'.';

    -- ==========================================================================
    -- 3. SIMULAZIONE: SOLO L'ESITO
    -- ==========================================================================
    IF @simulazione = 1
    BEGIN

        SELECT

             esito                    = N'FALLIREBBE'
            ,giorno_atteso            = @giorno
            ,ultimo_giorno_completato = @ultimo_completato
            ,messaggio                = @msg

        ;

        RETURN 0;

    END;

    -- ==========================================================================
    -- 4. ALERT (NON BLOCCANTE) ED ERRORE: IL JOB TERMINA IN ERRORE
    -- ==========================================================================
    SET @P_Body =
          N'Riscontrato un errore nel processo.'  + CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10)
        + N'Nome Object: '   + @NomeObject        + CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10)
        + N'Data e Ora dell''Errore: ' + @DT      + CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10)
        + N'Passaggio Job: ' + @Passaggio         + CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10)
        + N'Istanza: '       + @Istanza           + CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10)
        + N'Giorno: '        + CONVERT(NVARCHAR(10), @giorno, 23) + CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10)
        + @msg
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
        -- Mail non inviata: l'errore del backup viene comunque sollevato
    END CATCH;

    THROW 50031, @msg, 1;

END;
GO
