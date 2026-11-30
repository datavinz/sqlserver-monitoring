-- ============================================================
-- Script       : 54_dbo.Check_TEMPDB_LOG_DELTA.sql
-- Modulo       : baseline
-- Scopo        : Calcola la latenza di scrittura dei file di TempDB fra due
--                rilevazioni consecutive e il bilanciamento dei file dati
--                (@p_modo = 'd'), oppure il trend degli ultimi 30 giorni
--                (@p_modo = 'm').
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.TEMPDB_LOG alimentata da dbo.Insert_TEMPDB_LOG.
-- Effetti      : nessuno: sola lettura.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Check_TEMPDB_LOG_DELTA
    @p_modo NVARCHAR(2) = 'd'
AS
-- Diagnostica tempdb: latenza di scrittura per periodo e salute file
-- Database: dbSERVER_MONITOR | Istanza: {{ISTANZA_PRINCIPALE}}
-- Modalita:
--   d : ultimo periodo, 9 righe (8 data file + log) + bilanciamento
--   m : ultimi 30 giorni, 9 righe per giorno (trend)
-- Soglie warning (= intervento richiesto):
--   DATA (tempdev*) : avg_write_ms > 250 ms (storage degradato in modo persistente)
--   LOG  (templog)  : avg_write_ms > 100 ms (attesa sincrone persistente)
--   BILANCIAMENTO   : differenza > 20% tra file piu piccolo e piu grande
-- warning NULL = riga non valutabile (restart o volume I/O troppo basso)
BEGIN

    DECLARE @data_count    INT;
    DECLARE @data_size_min DECIMAL(10, 2);
    DECLARE @data_size_max DECIMAL(10, 2);

    DROP TABLE IF EXISTS #delta;

    ;WITH
    A AS
    ( -- CONTATORI GREZZI CON RILEVAZIONE PRECEDENTE

        SELECT

             file_tempdb_name
            ,num_of_writes
            ,io_stall_write_ms
            ,dt
            ,writes_prec = LAG(num_of_writes)     OVER (PARTITION BY file_tempdb_name ORDER BY dt)
            ,stall_prec  = LAG(io_stall_write_ms) OVER (PARTITION BY file_tempdb_name ORDER BY dt)
            ,dt_prec     = LAG(dt)                OVER (PARTITION BY file_tempdb_name ORDER BY dt)

        FROM dbo.TEMPDB_LOG

    )

    SELECT

         file_tempdb_name
        ,day             = CONVERT(DATE, dt)
        ,ore_trascorse   = CONVERT(DECIMAL(10, 2), DATEDIFF(MINUTE, dt_prec, dt) / 60.0)
        ,writes_delta    = num_of_writes - writes_prec
        ,avg_write_ms    =
          CASE
              WHEN num_of_writes - writes_prec > 0
              THEN CONVERT(DECIMAL(10, 2), 1.0 * (io_stall_write_ms - stall_prec) / (num_of_writes - writes_prec))
          END

    INTO #delta
    FROM A
    WHERE writes_prec IS NOT NULL;

    -- ===== DAILY =====
    IF @p_modo = 'd'
    BEGIN

        -- Result set 1: latenza ultimo periodo (9 righe)
        SELECT

             file_tempdb_name
            ,day
            ,ore_trascorse
            ,avg_write_ms
            ,warning =
              CASE
                  WHEN writes_delta < 0                                                         THEN NULL
                  WHEN writes_delta < 1000                                                      THEN NULL
                  WHEN file_tempdb_name = 'templog' AND avg_write_ms > 100.0                    THEN 1
                  WHEN file_tempdb_name != 'templog' AND avg_write_ms > 250.0                   THEN 1
                  ELSE 0
              END

        FROM #delta
        WHERE day = (SELECT MAX(day) FROM #delta)
        ORDER BY file_tempdb_name;

        -- Result set 2: bilanciamento data file tempdb
        SELECT
             @data_count    = COUNT(*)
            ,@data_size_min = CONVERT(DECIMAL(10, 2), MIN(size * 8.0 / 1024))
            ,@data_size_max = CONVERT(DECIMAL(10, 2), MAX(size * 8.0 / 1024))
        FROM sys.master_files
        WHERE database_id = DB_ID('tempdb')
        AND type_desc = 'ROWS';

        SELECT

             check_name = 'BILANCIAMENTO_DATA'
            ,detail     = CONCAT(
                             @data_count, ' file'
                            ,CASE
                                 WHEN @data_size_min = @data_size_max THEN CONCAT(', ', @data_size_min, ' MB ciascuno')
                                 ELSE CONCAT(', range ', @data_size_min, ' - ', @data_size_max, ' MB')
                             END
                          )
            ,warning    =
              CASE
                  WHEN @data_size_min = 0 THEN NULL
                  WHEN 100.0 * (@data_size_max - @data_size_min) / @data_size_min > 20.0 THEN 1
                  ELSE 0
              END;

    END;

    -- ===== MONTHLY =====
    IF @p_modo = 'm'
    BEGIN

        SELECT

             file_tempdb_name
            ,day
            ,ore_trascorse
            ,avg_write_ms
            ,warning =
              CASE
                  WHEN writes_delta < 0                                                         THEN NULL
                  WHEN writes_delta < 1000                                                      THEN NULL
                  WHEN file_tempdb_name = 'templog' AND avg_write_ms > 100.0                    THEN 1
                  WHEN file_tempdb_name != 'templog' AND avg_write_ms > 250.0                   THEN 1
                  ELSE 0
              END

        FROM #delta
        WHERE day >= CONVERT(DATE, DATEADD(DAY, -30, GETDATE()))
        ORDER BY day, file_tempdb_name;

    END;

    DROP TABLE IF EXISTS #delta;

END;
GO
