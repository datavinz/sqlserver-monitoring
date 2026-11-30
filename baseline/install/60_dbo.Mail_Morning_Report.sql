-- ============================================================
-- Script       : 60_dbo.Mail_Morning_Report.sql
-- Modulo       : baseline
-- Scopo        : Compone e invia con Database Mail il report mattutino sullo
--                stato dell'istanza, in HTML, con un semaforo per ogni
--                controllo: 1 variazioni di utenti e permessi (dbo.AUDIT_UTENTI);
--                2 esito del backup dell'audit e stato del trasferimento continuo
--                (job del modulo server-audit); 3 job da sorvegliare
--                (dbo.Analisi_Job_Fondamentali); 4 storage del volume D
--                dell'istanza principale; 5 storage dell'istanza secondaria
--                (Linked Server); 6 scritture di TempDB (dbo.TEMPDB_LOG);
--                7 degrado delle attese (dbo.WAITSTATS).
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : tabelle e procedure di baseline; dbo.AUDIT_UTENTI (user-audit);
--                Linked Server verso l'istanza secondaria; profilo di Database
--                Mail.
-- Effetti      : invia una mail. Un errore in un controllo non ferma il report:
--                il controllo risulta WARNING con il messaggio di errore; un
--                errore nell'invio fa fallire la procedura.
-- Note         : eseguita dal job MORNING_REPORT alle 09:03, dopo
--                AUDIT_UTENTI_MERGE (08:45) e CHECK_DAILY (08:55). Destinatari
--                scritti nella procedura.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Mail_Morning_Report
AS
BEGIN
    SET NOCOUNT ON;

    -- ================================================================
    -- VARIABILI GENERALI
    -- ================================================================
    DECLARE @dt_report  NVARCHAR(20) = CONVERT(NVARCHAR, GETDATE(), 120);
    DECLARE @dt_oggi    DATE         = CAST(GETDATE() AS DATE);

    -- Stato e dettaglio per ogni check
    DECLARE @stato_utenti    NVARCHAR(10) = 'N/D', @det_utenti    NVARCHAR(500) = '';
    DECLARE @stato_audit_bck NVARCHAR(10) = 'N/D', @det_audit_bck NVARCHAR(500) = '';
    DECLARE @stato_job       NVARCHAR(10) = 'N/D', @det_job       NVARCHAR(500) = '';
    DECLARE @stato_stor_princ   NVARCHAR(10) = 'N/D', @det_stor_princ   NVARCHAR(500) = '';
    DECLARE @stato_stor_sec    NVARCHAR(10) = 'N/D', @det_stor_sec    NVARCHAR(500) = '';
    DECLARE @stato_tempdb    NVARCHAR(10) = 'N/D', @det_tempdb    NVARCHAR(500) = '';
    DECLARE @stato_waits     NVARCHAR(10) = 'N/D', @det_waits     NVARCHAR(500) = '';

    -- Subject
    DECLARE @Subject     NVARCHAR(255);

    -- HTML
    DECLARE @HtmlHeader  NVARCHAR(MAX);
    DECLARE @HtmlRows    NVARCHAR(MAX);
    DECLARE @HtmlFooter  NVARCHAR(MAX);
    DECLARE @HtmlBody    NVARCHAR(MAX);


    -- ================================================================
    -- CHECK 1: SICUREZZA - Variazioni Utenti e Permessi
    -- Fonte: dbo.AUDIT_UTENTI (SCD2)
    -- Il job AUDIT_UTENTI_MERGE (dbo.Merge_Permessi_Utenti) gira alle 08:45.
    -- Nuovi record inseriti oggi = variazioni rilevate.
    -- ================================================================
    BEGIN TRY

        DECLARE @var_tot  INT = 0;
        DECLARE @var_crit INT = 0;

        -- Variazioni totali: record inseriti oggi dalla MERGE SCD2
        SELECT @var_tot = COUNT(*)
        FROM dbo.AUDIT_UTENTI
        WHERE data_inserimento >= @dt_oggi;

        -- Variazioni critiche: nuove concessioni di ruoli ampi
        SELECT @var_crit = COUNT(*)
        FROM dbo.AUDIT_UTENTI
        WHERE (1=1)
        AND data_inserimento >= @dt_oggi
        AND is_current = 1
        AND (
                server_role IN ('sysadmin', 'securityadmin', 'serveradmin',
                                'setupadmin', 'dbcreator', 'bulkadmin')
             OR db_role = 'db_owner'
            );

        -- Revoche di ruoli ampi: record chiusi oggi senza sostituzione equivalente
        SELECT @var_crit = @var_crit + COUNT(*)
        FROM dbo.AUDIT_UTENTI AS AU
        WHERE (1=1)
        AND AU.data_fine_validita >= @dt_oggi
        AND AU.is_current = 0
        AND (
                AU.server_role IN ('sysadmin', 'securityadmin', 'serveradmin',
                                   'setupadmin', 'dbcreator', 'bulkadmin')
             OR AU.db_role = 'db_owner'
            )
        AND NOT EXISTS (
            SELECT 1
            FROM dbo.AUDIT_UTENTI AS S
            WHERE (1=1)
            AND S.data_inserimento >= @dt_oggi
            AND S.is_current       = 1
            AND S.source_instance  = AU.source_instance
            AND S.server_login     = AU.server_login
            AND S.server_role      = AU.server_role
            AND S.database_name    = AU.database_name
            AND S.db_role          = AU.db_role
        );

        IF @var_tot = 0
        BEGIN
            SET @stato_utenti = 'OK';
            SET @det_utenti   = 'Nessuna variazione';
        END
        ELSE IF @var_crit > 0
        BEGIN
            SET @stato_utenti = 'DANGER';
            SET @det_utenti   = CAST(@var_crit AS VARCHAR)
                              + ' variaz. ruoli ampi su '
                              + CAST(@var_tot AS VARCHAR) + ' totali';
        END
        ELSE
        BEGIN
            SET @stato_utenti = 'WARNING';
            SET @det_utenti   = CAST(@var_tot AS VARCHAR) + ' variazioni rilevate';
        END;

    END TRY
    BEGIN CATCH
        SET @stato_utenti = 'WARNING';
        SET @det_utenti   = 'Errore: '
                          + REPLACE(REPLACE(LEFT(ERROR_MESSAGE(), 200), '<', ''), '>', '');
    END CATCH;


    -- ================================================================
    -- CHECK 2: SICUREZZA - Esecuzione Audit Notturno
    -- Fonte: msdb.dbo.sysjobhistory + msdb.dbo.sysjobs
    -- Il job AUDIT_BCK_DAILY gira alle 06:45.
    -- Verifica: (a) esecuzione avvenuta oggi,
    --           (b) esito dell'ultima esecuzione,
    --           (c) stato abilitazione di AUDIT_TRASFERIMENTO
    --               (se rimasto disabilitato, il flusso continuo
    --               e' fermo e i file .sqlaudit si accumulano).
    -- ================================================================
    BEGIN TRY

        DECLARE @bck_job_id      UNIQUEIDENTIFIER;
        DECLARE @bck_run_status  INT = -1;     -- -1 = nessuna esecuzione trovata
        DECLARE @bck_run_date    INT;
        DECLARE @bck_run_time    INT;
        DECLARE @trasf_enabled   TINYINT = 0;
        DECLARE @bck_run_fmt     NVARCHAR(20) = '';

        -- Recupero job_id di AUDIT_BCK_DAILY
        SELECT @bck_job_id = job_id
        FROM msdb.dbo.sysjobs
        WHERE name = N'AUDIT_BCK_DAILY';

        IF @bck_job_id IS NULL
        BEGIN
            SET @stato_audit_bck = 'DANGER';
            SET @det_audit_bck   = 'Job AUDIT_BCK_DAILY non trovato in sysjobs';
        END
        ELSE
        BEGIN

            -- Ultima esecuzione complessiva (step_id = 0) di oggi
            SELECT TOP 1
                 @bck_run_status = H.run_status
                ,@bck_run_date   = H.run_date
                ,@bck_run_time   = H.run_time
            FROM msdb.dbo.sysjobhistory AS H
            WHERE H.job_id  = @bck_job_id
              AND H.step_id = 0
              AND H.run_date >= CONVERT(INT,
                    CONVERT(VARCHAR(8), @dt_oggi, 112))
            ORDER BY H.run_date DESC, H.run_time DESC;

            -- Formattazione data/ora esecuzione per il dettaglio
            IF @bck_run_status <> -1
            BEGIN
                SET @bck_run_fmt =
                      SUBSTRING(CAST(@bck_run_date AS VARCHAR(8)), 7, 2) + '/'
                    + SUBSTRING(CAST(@bck_run_date AS VARCHAR(8)), 5, 2) + ' '
                    + RIGHT('00' + CAST(@bck_run_time / 10000 AS VARCHAR), 2) + ':'
                    + RIGHT('00' + CAST((@bck_run_time / 100) % 100 AS VARCHAR), 2);
            END;

            -- Stato abilitazione di AUDIT_TRASFERIMENTO
            SELECT @trasf_enabled = ISNULL(J.[enabled], 0)
            FROM msdb.dbo.sysjobs AS J
            WHERE J.name = N'AUDIT_TRASFERIMENTO';

            -- Valutazione stato finale
            IF @bck_run_status = -1
            BEGIN
                SET @stato_audit_bck = 'DANGER';
                SET @det_audit_bck   = 'Nessuna esecuzione trovata oggi';
            END
            ELSE IF @bck_run_status = 1 AND @trasf_enabled = 1
            BEGIN
                SET @stato_audit_bck = 'OK';
                SET @det_audit_bck   = 'Eseguito OK (' + @bck_run_fmt
                                     + ') - TRASFERIMENTO abilitato';
            END
            ELSE IF @bck_run_status = 1 AND @trasf_enabled = 0
            BEGIN
                -- Job notturno OK ma il trasferimento e' rimasto spento:
                -- scenario tipico se lo step di riabilitazione e' fallito
                SET @stato_audit_bck = 'DANGER';
                SET @det_audit_bck   = 'Eseguito OK (' + @bck_run_fmt
                                     + ') ma AUDIT_TRASFERIMENTO disabilitato';
            END
            ELSE IF @bck_run_status = 0
            BEGIN
                SET @stato_audit_bck = 'DANGER';
                SET @det_audit_bck   = 'Ultima esecuzione FALLITA (' + @bck_run_fmt + ')';
            END
            ELSE
            BEGIN
                -- run_status: 2=Retry, 3=Canceled, 4=In Progress
                SET @stato_audit_bck = 'WARNING';
                SET @det_audit_bck   = 'Stato esecuzione: '
                                     + CASE @bck_run_status
                                           WHEN 2 THEN 'Retry'
                                           WHEN 3 THEN 'Canceled'
                                           WHEN 4 THEN 'In Progress'
                                           ELSE CAST(@bck_run_status AS VARCHAR)
                                       END
                                     + ' (' + @bck_run_fmt + ')';
            END;

        END;

    END TRY
    BEGIN CATCH
        SET @stato_audit_bck = 'WARNING';
        SET @det_audit_bck   = 'Errore: '
                             + REPLACE(REPLACE(LEFT(ERROR_MESSAGE(), 200), '<', ''), '>', '');
    END CATCH;


    -- ================================================================
    -- CHECK 3: PIPELINE - Job Fondamentali
    -- Fonte: dbo.Analisi_Job_Fondamentali (procedura esistente)
    -- Approccio: richiamo diretto della procedura via INSERT ... EXEC,
    -- per garantire coerenza al 100% con l'analisi manuale.
    -- CARICO_NOTTURNO viene escluso perche' storicamente sempre N/D.
    -- ================================================================
    BEGIN TRY

        IF OBJECT_ID('tempdb..#analisi_job') IS NOT NULL DROP TABLE #analisi_job;

        CREATE TABLE #analisi_job
        (
             id               INT             NULL
            ,id_importazione  INT             NULL
            ,nome_job         NVARCHAR(200)   NULL
            ,istanza          NVARCHAR(50)    NULL
            ,giorno           INT             NULL
            ,orario_inizio    TIME(7)         NULL
            ,ora_massima      TIME(7)         NULL
            ,check_start_time NVARCHAR(20)    NULL
            ,durata           INT             NULL
            ,durata_media     INT             NULL
            ,check_avg_time   NVARCHAR(20)    NULL
            ,data_modifica    DATE            NULL
        );

        INSERT INTO #analisi_job
        EXEC dbo.Analisi_Job_Fondamentali;

        DECLARE @job_tot        INT = 0;
        DECLARE @job_ok         INT = 0;
        DECLARE @job_mancanti   INT = 0;
        DECLARE @job_fuori_ora  INT = 0;
        DECLARE @job_fuori_rng  INT = 0;

        -- Escludiamo CARICO_NOTTURNO (sempre N/D per motivi storici)
        SELECT @job_tot = COUNT(*)
        FROM #analisi_job
        WHERE nome_job IS NULL OR nome_job <> 'CARICO_NOTTURNO';

        -- Job OK (in orario E in range)
        SELECT @job_ok = COUNT(*)
        FROM #analisi_job
        WHERE (nome_job IS NULL OR nome_job <> 'CARICO_NOTTURNO')
          AND check_start_time = 'OK'
          AND check_avg_time   = 'OK';

        -- Job non eseguiti (N/D escluso CARICO_NOTTURNO)
        SELECT @job_mancanti = COUNT(*)
        FROM #analisi_job
        WHERE (nome_job IS NULL OR nome_job <> 'CARICO_NOTTURNO')
          AND (check_start_time = 'N/D' OR check_avg_time = 'N/D');

        -- Job fuori orario
        SELECT @job_fuori_ora = COUNT(*)
        FROM #analisi_job
        WHERE (nome_job IS NULL OR nome_job <> 'CARICO_NOTTURNO')
          AND check_start_time = 'FUORI ORARIO';

        -- Job fuori range durata
        SELECT @job_fuori_rng = COUNT(*)
        FROM #analisi_job
        WHERE (nome_job IS NULL OR nome_job <> 'CARICO_NOTTURNO')
          AND check_avg_time = 'FUORI RANGE';

        -- Determinazione stato finale
        IF @job_mancanti > 0
        BEGIN
            SET @stato_job = 'DANGER';
            SET @det_job   = CAST(@job_mancanti AS VARCHAR) + ' non eseguiti su '
                           + CAST(@job_tot AS VARCHAR);
            IF (@job_fuori_ora + @job_fuori_rng) > 0
                SET @det_job = @det_job + ', ' + CAST(@job_fuori_ora + @job_fuori_rng AS VARCHAR)
                             + ' fuori orario/range';
        END
        ELSE IF (@job_fuori_ora + @job_fuori_rng) > 0
        BEGIN
            SET @stato_job = 'WARNING';
            SET @det_job   = CAST(@job_fuori_ora + @job_fuori_rng AS VARCHAR)
                           + ' fuori orario/range su ' + CAST(@job_tot AS VARCHAR);
        END
        ELSE
        BEGIN
            SET @stato_job = 'OK';
            SET @det_job   = CAST(@job_ok AS VARCHAR) + '/' + CAST(@job_tot AS VARCHAR)
                           + ' eseguiti regolarmente';
        END;

        IF OBJECT_ID('tempdb..#analisi_job') IS NOT NULL DROP TABLE #analisi_job;

    END TRY
    BEGIN CATCH
        SET @stato_job = 'WARNING';
        SET @det_job   = 'Errore chiamata Analisi_Job_Fondamentali: '
                       + REPLACE(REPLACE(LEFT(ERROR_MESSAGE(), 180), '<', ''), '>', '');
        IF OBJECT_ID('tempdb..#analisi_job') IS NOT NULL DROP TABLE #analisi_job;
    END CATCH;


    -- ================================================================
    -- CHECK 4: PLATFORM - Storage istanza principale (Volume D)
    -- Fonte: sys.dm_os_volume_stats (locale)
    -- Soglie occupato Vol D: OK < 1800 | WARNING 1800-2000 | DANGER >= 2000
    -- ================================================================
    BEGIN TRY

        DECLARE @d_princ_occ DECIMAL(18, 2) = 0;
        DECLARE @d_princ_tot DECIMAL(18, 2) = 0;
        DECLARE @d_princ_lib DECIMAL(18, 2) = 0;
        DECLARE @d_princ_pct INT = 0;

        SELECT TOP 1

             @d_princ_tot = CAST(vs.total_bytes / 1073741824.0 AS DECIMAL(18, 2))
            ,@d_princ_lib = CAST(vs.available_bytes / 1073741824.0 AS DECIMAL(18, 2))
            ,@d_princ_occ = CAST((vs.total_bytes - vs.available_bytes) / 1073741824.0 AS DECIMAL(18, 2))

        FROM sys.master_files AS MF
        CROSS APPLY sys.dm_os_volume_stats(MF.database_id, MF.file_id) AS vs
        WHERE LEFT(vs.volume_mount_point, 1) = 'D';

        SET @d_princ_pct = CAST(@d_princ_occ * 100.0 / NULLIF(@d_princ_tot, 0) AS INT);

        SET @det_stor_princ = 'Vol D: '
                         + CAST(CAST(@d_princ_occ AS INT) AS VARCHAR) + '/'
                         + CAST(CAST(@d_princ_tot AS INT) AS VARCHAR) + ' GB ('
                         + CAST(@d_princ_pct AS VARCHAR) + '%) - Liberi: '
                         + CAST(CAST(@d_princ_lib AS INT) AS VARCHAR) + ' GB';

        IF @d_princ_occ >= 3100
            SET @stato_stor_princ = 'DANGER';
        ELSE IF @d_princ_occ >= 3000
            SET @stato_stor_princ = 'WARNING';
        ELSE
            SET @stato_stor_princ = 'OK';

    END TRY
    BEGIN CATCH
        SET @stato_stor_princ = 'WARNING';
        SET @det_stor_princ   = 'Errore: '
                           + REPLACE(REPLACE(LEFT(ERROR_MESSAGE(), 200), '<', ''), '>', '');
    END CATCH;


    -- ================================================================
    -- CHECK 5: PLATFORM - Storage istanza secondaria
    -- Fonte: Linked Server [{{IP_SECONDARIA}}] via OPENQUERY
    -- Soglie percentuali: OK < 85% | WARNING 85-95% | DANGER >= 95%
    -- ================================================================
    BEGIN TRY

        IF OBJECT_ID('tempdb..#stor_sec') IS NOT NULL DROP TABLE #stor_sec;

        SELECT volume, free_gb, used_gb, totale_gb, pct_used
        INTO #stor_sec
        FROM OPENQUERY([{{IP_SECONDARIA}}], '
            SELECT DISTINCT
                 volume    = LEFT(vs.volume_mount_point, 1)
                ,free_gb   = CAST(vs.available_bytes / 1073741824.0 AS DECIMAL(18, 2))
                ,used_gb   = CAST((vs.total_bytes - vs.available_bytes) / 1073741824.0 AS DECIMAL(18, 2))
                ,totale_gb = CAST(vs.total_bytes / 1073741824.0 AS DECIMAL(18, 2))
                ,pct_used  = CAST((vs.total_bytes - vs.available_bytes) * 100.0
                                  / vs.total_bytes AS INT)
            FROM sys.master_files AS MF
            CROSS APPLY sys.dm_os_volume_stats(MF.database_id, MF.file_id) AS vs
        ');

        DECLARE @max_pct_sec INT = 0;
        SELECT @max_pct_sec = MAX(pct_used) FROM #stor_sec;

        -- Costruzione dettaglio
        SET @det_stor_sec = '';
        SELECT @det_stor_sec = @det_stor_sec
             + volume + ': '
             + CAST(pct_used AS VARCHAR) + '% ('
             + CAST(CAST(free_gb AS INT) AS VARCHAR) + ' GB liberi) '
        FROM #stor_sec
        ORDER BY volume;
        SET @det_stor_sec = RTRIM(@det_stor_sec);

        IF @max_pct_sec >= 95
            SET @stato_stor_sec = 'DANGER';
        ELSE IF @max_pct_sec >= 85
            SET @stato_stor_sec = 'WARNING';
        ELSE
            SET @stato_stor_sec = 'OK';

        IF OBJECT_ID('tempdb..#stor_sec') IS NOT NULL DROP TABLE #stor_sec;

    END TRY
    BEGIN CATCH
        SET @stato_stor_sec = 'WARNING';
        SET @det_stor_sec   = 'Linked server non raggiungibile: '
                          + REPLACE(REPLACE(LEFT(ERROR_MESSAGE(), 200), '<', ''), '>', '');
        IF OBJECT_ID('tempdb..#stor_sec') IS NOT NULL DROP TABLE #stor_sec;
    END CATCH;


    -- ================================================================
    -- CHECK 6: PLATFORM - TempDB I/O Write Performance (delta)
    -- Fonte: dbo.TEMPDB_LOG (baseline storicizzata)
    -- Il delta tra due rilevazioni consecutive restituisce la latenza
    -- reale del periodo (~24h), non la media cumulativa dal restart.
    -- Soglie avg_write_ms (su finestra ~24h):
    --   DATA (tempdev*) : > 250 ms = DANGER
    --   LOG  (templog)  : > 100 ms = DANGER
    -- Prerequisito: Insert_TEMPDB_LOG deve girare prima (step 7 CHECK_DAILY)
    -- ================================================================
    BEGIN TRY

        DECLARE @tempdb_warn     INT = 0;
        DECLARE @tempdb_max_data DECIMAL(10, 2) = 0;
        DECLARE @tempdb_max_log  DECIMAL(10, 2) = 0;
        DECLARE @tempdb_files    INT = 0;
        DECLARE @tempdb_restart  BIT = 0;
        DECLARE @tempdb_low_vol  BIT = 0;

        IF OBJECT_ID('tempdb..#tmpdb_delta') IS NOT NULL DROP TABLE #tmpdb_delta;

        ;WITH
        A AS
        ( -- CONTATORI CON RILEVAZIONE PRECEDENTE

            SELECT

                 file_tempdb_name
                ,num_of_writes
                ,io_stall_write_ms
                ,dt
                ,writes_prec = LAG(num_of_writes)     OVER (PARTITION BY file_tempdb_name ORDER BY dt)
                ,stall_prec  = LAG(io_stall_write_ms) OVER (PARTITION BY file_tempdb_name ORDER BY dt)

            FROM dbo.TEMPDB_LOG

        )

        SELECT

             file_tempdb_name
            ,writes_delta = num_of_writes - writes_prec
            ,avg_write_ms =
              CASE
                  WHEN num_of_writes - writes_prec > 0
                  THEN CONVERT(DECIMAL(10, 2), 1.0 * (io_stall_write_ms - stall_prec) / (num_of_writes - writes_prec))
              END

        INTO #tmpdb_delta
        FROM A
        WHERE writes_prec IS NOT NULL
        AND dt = (SELECT MAX(dt) FROM dbo.TEMPDB_LOG);

        SELECT @tempdb_files = COUNT(*) FROM #tmpdb_delta;

        IF @tempdb_files = 0
        BEGIN
            SET @stato_tempdb = 'N/D';
            SET @det_tempdb   = 'Dati insufficienti in TEMPDB_LOG (servono almeno 2 rilevazioni)';
        END
        ELSE
        BEGIN

            -- Verifica restart (delta negativo)
            IF EXISTS (SELECT 1 FROM #tmpdb_delta WHERE writes_delta < 0)
                SET @tempdb_restart = 1;

            -- Verifica volume basso
            IF NOT EXISTS (SELECT 1 FROM #tmpdb_delta WHERE writes_delta >= 1000)
                SET @tempdb_low_vol = 1;

            IF @tempdb_restart = 1
            BEGIN
                SET @stato_tempdb = 'N/D';
                SET @det_tempdb   = 'Restart istanza rilevato, delta non valutabile';
            END
            ELSE IF @tempdb_low_vol = 1
            BEGIN
                SET @stato_tempdb = 'N/D';
                SET @det_tempdb   = 'Volume scritture troppo basso per valutazione';
            END
            ELSE
            BEGIN

                -- Worst case data file
                SELECT @tempdb_max_data = ISNULL(MAX(avg_write_ms), 0)
                FROM #tmpdb_delta
                WHERE file_tempdb_name != 'templog'
                AND writes_delta >= 1000;

                -- Log file
                SELECT @tempdb_max_log = ISNULL(MAX(avg_write_ms), 0)
                FROM #tmpdb_delta
                WHERE file_tempdb_name = 'templog'
                AND writes_delta >= 1000;

                -- Conteggio warning
                SELECT @tempdb_warn = COUNT(*)
                FROM #tmpdb_delta
                WHERE writes_delta >= 1000
                AND (
                        (file_tempdb_name != 'templog' AND avg_write_ms > 250.0)
                     OR (file_tempdb_name = 'templog'  AND avg_write_ms > 100.0)
                    );

                SET @det_tempdb = 'Data: '
                                + CAST(CAST(@tempdb_max_data AS INT) AS VARCHAR) + ' ms'
                                + ' - Log: '
                                + CAST(CAST(@tempdb_max_log AS INT) AS VARCHAR) + ' ms'
                                + ' (delta ~24h)';

                IF @tempdb_warn > 0
                    SET @stato_tempdb = 'DANGER';
                ELSE
                    SET @stato_tempdb = 'OK';

            END;

        END;

        IF OBJECT_ID('tempdb..#tmpdb_delta') IS NOT NULL DROP TABLE #tmpdb_delta;

    END TRY
    BEGIN CATCH
        SET @stato_tempdb = 'WARNING';
        SET @det_tempdb   = 'Errore: '
                          + REPLACE(REPLACE(LEFT(ERROR_MESSAGE(), 200), '<', ''), '>', '');
        IF OBJECT_ID('tempdb..#tmpdb_delta') IS NOT NULL DROP TABLE #tmpdb_delta;
    END CATCH;

    -- ================================================================
    -- CHECK 7: PLATFORM - Wait Stats Degrado
    -- Fonte: dbo.WAITSTATS (baseline storicizzata)
    -- Criterio: degrado = avg odierno > 2x avg di 7gg/30gg fa
    -- ================================================================
    BEGIN TRY

        DECLARE @dt_ref           DATE;
        DECLARE @degrado_7        INT = 0;
        DECLARE @degrado_30       INT = 0;
        DECLARE @degrado_entrambi INT = 0;

        -- Data piu' recente disponibile in WAITSTATS
        SELECT @dt_ref = MAX(DT) FROM dbo.WAITSTATS;

        IF @dt_ref IS NOT NULL
        BEGIN

            ;WITH
            A AS
            ( -- SNAPSHOT PIU' RECENTE
                SELECT WAIT_TYPE, WAIT_TIME_AVG
                FROM dbo.WAITSTATS
                WHERE DT = @dt_ref
            )
            ,B AS
            ( -- SNAPSHOT 7 GIORNI FA
                SELECT WAIT_TYPE, WAIT_TIME_AVG
                FROM dbo.WAITSTATS
                WHERE DT = DATEADD(DAY, -7, @dt_ref)
            )
            ,C AS
            ( -- SNAPSHOT 30 GIORNI FA
                SELECT WAIT_TYPE, WAIT_TIME_AVG
                FROM dbo.WAITSTATS
                WHERE DT = DATEADD(DAY, -30, @dt_ref)
            )
            ,D AS
            ( -- ANALISI DEGRADO
                SELECT

                     WAIT_TYPE = A.WAIT_TYPE
                    ,deg7  =
                        CASE
                            WHEN ISNULL(B.WAIT_TIME_AVG, 0) > 0
                                 AND A.WAIT_TIME_AVG > 2 * B.WAIT_TIME_AVG
                            THEN 1
                            ELSE 0
                        END
                    ,deg30 =
                        CASE
                            WHEN ISNULL(C.WAIT_TIME_AVG, 0) > 0
                                 AND A.WAIT_TIME_AVG > 2 * C.WAIT_TIME_AVG
                            THEN 1
                            ELSE 0
                        END

                FROM A
                LEFT JOIN B ON A.WAIT_TYPE = B.WAIT_TYPE
                LEFT JOIN C ON A.WAIT_TYPE = C.WAIT_TYPE
            )
            SELECT
                 @degrado_7        = SUM(CASE WHEN deg7 = 1 THEN 1 ELSE 0 END)
                ,@degrado_30       = SUM(CASE WHEN deg30 = 1 THEN 1 ELSE 0 END)
                ,@degrado_entrambi = SUM(CASE WHEN deg7 = 1 AND deg30 = 1 THEN 1 ELSE 0 END)
            FROM D;

            IF @degrado_entrambi > 0
            BEGIN
                SET @stato_waits = 'DANGER';
                SET @det_waits   = CAST(@degrado_entrambi AS VARCHAR)
                                 + ' wait degradati (7gg+30gg)';
            END
            ELSE IF @degrado_7 > 0
            BEGIN
                SET @stato_waits = 'WARNING';
                SET @det_waits   = CAST(@degrado_7 AS VARCHAR)
                                 + ' wait degradati (7gg)';
            END
            ELSE
            BEGIN
                SET @stato_waits = 'OK';
                SET @det_waits   = 'Nessun degrado (rif. '
                                 + CONVERT(VARCHAR(10), @dt_ref, 23) + ')';
            END;

        END
        ELSE
        BEGIN
            SET @stato_waits = 'N/D';
            SET @det_waits   = 'Nessun dato in WAITSTATS';
        END;

    END TRY
    BEGIN CATCH
        SET @stato_waits = 'WARNING';
        SET @det_waits   = 'Errore: '
                         + REPLACE(REPLACE(LEFT(ERROR_MESSAGE(), 200), '<', ''), '>', '');
    END CATCH;


    -- ================================================================
    -- SUBJECT MAIL
    -- ================================================================
    SET @Subject = N'MORNING REPORT - '
                 + CONVERT(NVARCHAR(10), @dt_oggi, 120);


    -- ================================================================
    -- DATASET DI RENDERING (7 righe fisse)
    -- ================================================================
    IF OBJECT_ID('tempdb..#stati_render') IS NOT NULL
        DROP TABLE #stati_render;

    CREATE TABLE #stati_render (
         ordine    INT
        ,ambito    NVARCHAR(50)
        ,elemento  NVARCHAR(100)
        ,stato     NVARCHAR(10)
        ,dettaglio NVARCHAR(500)
    );

    INSERT INTO #stati_render (ordine, ambito, elemento, stato, dettaglio)
    VALUES
         (1,  N'Sicurezza', N'Variazioni Utenti e Permessi',     @stato_utenti,    @det_utenti)
        ,(2,  N'Pipeline',  N'Job Fondamentali (15 monitorati)', @stato_job,       @det_job)
        ,(3,  N'Platform',  N'Sql_Server Auditing (Bck+Daily_Loop)',    @stato_audit_bck, @det_audit_bck)
        ,(4,  N'Platform',  N'Storage principale - Volume D',     @stato_stor_princ,   @det_stor_princ)
        ,(5,  N'Platform',  N'Storage secondaria - Volumi',      @stato_stor_sec,    @det_stor_sec)
        ,(6,  N'Platform',  N'TempDB - I/O Write',               @stato_tempdb,    @det_tempdb)
        ,(7,  N'Platform',  N'Wait Stats - Degrado Attese',      @stato_waits,     @det_waits);


    -- ================================================================
    -- COSTRUZIONE RIGHE HTML
    -- Stile piatto
    -- Stato con sfondo cella colorato tenue
    -- ================================================================
    SELECT

         @HtmlRows =
            STRING_AGG
            (
                CAST
                (
                      N'<tr>'
                    + N'<td style="border:1px solid #d9d9d9; padding:6px; text-align:left; font-weight:bold;">'
                    + R.ambito + N'</td>'

                    + N'<td style="border:1px solid #d9d9d9; padding:6px; text-align:left;">'
                    + R.elemento + N'</td>'

                    + N'<td style="border:1px solid #d9d9d9; padding:6px; text-align:center; font-weight:bold; '
                    + R.stato_style + N'">'
                    + R.stato + N'</td>'

                    + N'<td style="border:1px solid #d9d9d9; padding:6px; text-align:left; color:#333333;">'
                    + R.dettaglio_html + N'</td>'
                    + N'</tr>'
                    AS NVARCHAR(MAX)
                )
                ,
                  N''
            ) WITHIN GROUP (ORDER BY R.ordine)

    FROM (
        SELECT

             ordine
            ,ambito
            ,elemento
            ,stato
            ,dettaglio_html =
                REPLACE(REPLACE(REPLACE(ISNULL(dettaglio, N''),
                    '&', '&amp;'), '<', '&lt;'), '>', '&gt;')
            ,stato_style =
                CASE stato
                    WHEN 'OK'      THEN N'background-color:#d4edda; color:#155724;'
                    WHEN 'WARNING' THEN N'background-color:#fff3cd; color:#856404;'
                    WHEN 'DANGER'  THEN N'background-color:#f8d7da; color:#721c24;'
                    ELSE                N'background-color:#e2e3e5; color:#6c757d;'
                END

        FROM #stati_render
    ) AS R;


    -- ================================================================
    -- HEADER HTML
    -- ================================================================
    SET @HtmlHeader =
          N'<html>'
        + N'<head>'
        + N'<meta http-equiv="Content-Type" content="text/html; charset=utf-8" />'
        + N'</head>'
        + N'<body style="margin:0; padding:0; background-color:#ffffff;">'
        + N'<div style="padding:24px; font-family:Arial, Helvetica, sans-serif;">'

        -- Titolo
        + N'<div style="font-size:22px; font-weight:bold; color:#1f1f1f; margin-bottom:6px;">'
        + N'MORNING REPORT'
        + N'</div>'

        -- Sottotitolo
        + N'<div style="font-size:13px; color:#666666; margin-bottom:16px;">'
        + N'Report giornaliero KPI operativi - data controllo: '
        + CONVERT(NVARCHAR(10), @dt_oggi, 103)
        + N' - istanza: {{ISTANZA_PRINCIPALE}}'
        + N'</div>'

        -- Apertura tabella
        + N'<table style="border-collapse:collapse; width:100%; font-size:11px;">'
        + N'<thead>'
        + N'<tr>'
        + N'<th style="border:1px solid #d9d9d9; padding:6px; background-color:#1f4e78; color:#ffffff; text-align:left; width:12%;">Ambito</th>'
        + N'<th style="border:1px solid #d9d9d9; padding:6px; background-color:#1f4e78; color:#ffffff; text-align:left; width:35%;">Elemento Monitorato</th>'
        + N'<th style="border:1px solid #d9d9d9; padding:6px; background-color:#1f4e78; color:#ffffff; text-align:center; width:13%;">Stato</th>'
        + N'<th style="border:1px solid #d9d9d9; padding:6px; background-color:#1f4e78; color:#ffffff; text-align:left; width:40%;">Dettaglio</th>'
        + N'</tr>'
        + N'</thead>'
        + N'<tbody>';


    -- ================================================================
    -- FOOTER HTML
    -- ================================================================
    SET @HtmlFooter =
          N'</tbody>'
        + N'</table>'

        + N'<div style="font-size:11px; color:#808080; margin-top:14px;">'
        + N'Mail generata automaticamente da SQL Server tramite Database Mail. '
        + N'Procedura: dbo.Mail_Morning_Report - Database: dbSERVER_MONITOR. '
        + N'</div>'

        + N'</div>'
        + N'</body>'
        + N'</html>';


    -- ================================================================
    -- COMPOSIZIONE FINALE
    -- ================================================================
    SET @HtmlBody = @HtmlHeader + @HtmlRows + @HtmlFooter;


    -- ================================================================
    -- INVIO EMAIL
    -- ================================================================
    EXEC msdb.dbo.sp_send_dbmail
         @profile_name = '{{PROFILO_MAIL}}'
        ,@recipients   = '{{EMAIL_UTENTE}}; {{EMAIL_UTENTE_2}}'
        ,@subject      = @Subject
        ,@body         = @HtmlBody
        ,@body_format  = 'HTML';


    -- Pulizia
    IF OBJECT_ID('tempdb..#stati_render') IS NOT NULL DROP TABLE #stati_render;

END;
GO
