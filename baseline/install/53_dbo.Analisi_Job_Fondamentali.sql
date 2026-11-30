-- ============================================================
-- Script       : 53_dbo.Analisi_Job_Fondamentali.sql
-- Modulo       : baseline
-- Scopo        : Verifica i job da sorvegliare (elenco nella procedura): orario
--                di inizio entro l'ora massima attesa e durata entro la media
--                storica piu' il 20% (5 secondi di tolleranza).
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.JOB_LOG alimentata da dbo.Insert_JOB_LOG.
-- Effetti      : nessuno: sola lettura.
-- Note         : usata anche dal morning report (dbo.Mail_Morning_Report). Il
--                giorno precedente si calcola come data, anche a cavallo del
--                mese (giorno e' un intero AAAAMMGG).
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Analisi_Job_Fondamentali
 AS
	WITH 
		--  Job da verificare, indicati manualmente
		A AS 
			(
				SELECT 
					nome_job 
				FROM (
						VALUES 
						('STORICO_LISTINI'), ('CARICO_SEDI_DEPOSITO'), ('CARICO_DEPOSITI'),
						('AGGIORNA_DEPOSITI'), ('CARICO_CONTABILITA'), ('CARICO_INVENTARIO'), ('CARICO_ORDINI'),
						('CARICO_DOCUMENTI'), ('CDC_ESTRAZIONI'), ('ESTRAZIONI_NOTTURNE'), ('CARICO_NOTTURNO'),
						('AGGIORNAMENTO MODELLI'), ('ETL_LISTINI'), ('CARICO_MOVIMENTI'),
						('CARICO_ARTICOLI'), ('CARICO_GIACENZE')
					) AS t(nome_job)
			)

		-- Selezione di tutti i job nell'intervallo di tempo definito per il controllo  
		,B AS (
				SELECT 
					id
					,nome_job
					,istanza
					,giorno
					,orario_inizio
					,durata
					,data_modifica
					,id_importazione
				FROM JOB_LOG
				WHERE 
					(giorno = (SELECT CONVERT(INT, CONVERT(CHAR(8), DATEADD(DAY, -1, CONVERT(DATE, CONVERT(CHAR(8), MAX(giorno)))), 112)) FROM JOB_LOG) AND orario_inizio > '08:56:00.0000000')
					OR (giorno = (SELECT MAX(giorno) FROM JOB_LOG) AND orario_inizio < '08:56:00.0000000')
			)

		-- Calcolo durata media (in secondi) e margini ± 20%  
		,C AS 
			(
				SELECT 
					nome_job,
					AVG(DATEDIFF(SECOND, '00:00:00', durata)) AS durata_media,
					AVG(DATEDIFF(SECOND, '00:00:00', durata)) * 0.8 AS durata_min,
					AVG(DATEDIFF(SECOND, '00:00:00', durata)) * 1.2 AS durata_max
				FROM JOB_LOG
				WHERE nome_job IN (SELECT nome_job FROM A)
				AND durata IS NOT NULL
				GROUP BY nome_job
			)

		-- Fasce orarie attese per ciascun job (modificabili)
		,D AS 
			(
			SELECT 
			* FROM (
						VALUES 

						('CARICO_GIACENZE',           '05:40:00'), -- 530
						('CARICO_ARTICOLI',           '05:40:00'), -- 534
						('CARICO_MOVIMENTI',          '05:40:00'), -- 526
						('ETL_LISTINI',               '03:00:00'), -- 246
						('AGGIORNAMENTO MODELLI',     '02:40:00'), -- 228
						('CARICO_NOTTURNO',           '01:30:00'), -- 112
						('ESTRAZIONI_NOTTURNE',       '01:00:00'), -- 048
						('CDC_ESTRAZIONI',            '00:30:00'), -- 012
						('CARICO_DOCUMENTI',          '00:30:00'), -- 011
						('CARICO_SEDI_DEPOSITO',      '00:10:00'), --  -- pianificato
						('CARICO_ORDINI',             '00:15:00'), -- 006
						('CARICO_INVENTARIO',         '00:15:00'), -- 006
						('CARICO_CONTABILITA',        '00:15:00'), -- 006
						('AGGIORNA_DEPOSITI',         '00:15:00'), -- 006
						('CARICO_DEPOSITI',           '00:15:00'), -- 005
						('STORICO_LISTINI',           '21:10:00')  --  -- pianificato

					) AS fasce(nome_job, ora_massima)
			)

		-- Risultato finale
		SELECT 
					id
					,id_importazione
					,a.nome_job
					,istanza
					,giorno
					,orario_inizio
					,d.ora_massima
					-- Verifica orario di inizio nel range atteso
					,CASE 
						WHEN D.nome_job IS NULL OR B.orario_inizio IS NULL THEN 'N/D'
						WHEN CAST(B.orario_inizio AS TIME) < CAST(D.ora_massima AS TIME) THEN 'OK'
						ELSE 'FUORI ORARIO'
					END AS check_start_time


					,(DATEDIFF(SECOND, '00:00:00', durata)) AS durata
					
					
					,durata_media

					-- Verifica durata: entro la media + 20%, con 5 secondi di tolleranza
					,CASE 
						WHEN C.nome_job IS NULL OR B.durata IS NULL THEN 'N/D'
						WHEN DATEDIFF(SECOND, '00:00:00', B.durata) < C.durata_max THEN 'OK'
						WHEN DATEDIFF(SECOND, '00:00:00', B.durata) - C.durata_max < 5 THEN 'OK'
						ELSE 'FUORI RANGE'
					END AS check_avg_time

			
			
					,data_modifica
		FROM A
		LEFT JOIN B ON A.nome_job = B.nome_job
		LEFT JOIN C ON B.nome_job = C.nome_job
		LEFT JOIN D ON B.nome_job = D.nome_job
		ORDER BY id_importazione DESC, giorno DESC, orario_inizio DESC
GO
