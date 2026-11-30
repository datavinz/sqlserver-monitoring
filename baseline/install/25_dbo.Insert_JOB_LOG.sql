-- ============================================================
-- Script       : 25_dbo.Insert_JOB_LOG.sql
-- Modulo       : baseline
-- Scopo        : Registra in dbo.JOB_LOG le esecuzioni delle ultime 24 ore dei
--                job di SQL Server Agent dell'istanza principale e
--                dell'istanza secondaria (Linked Server).
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.JOB_LOG (10_tabelle.sql); Linked Server verso l'istanza
--                secondaria, chiamato con il suo indirizzo IP.
-- Effetti      : inserisce una riga per job, con un nuovo id_importazione.
-- Note         : step 6 del job CHECK_DAILY.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Insert_JOB_LOG
	AS
	WITH 
	-- Cte A che seleziona tutte i job, sia ripetitivi (quindi molte righe) e sia singoli
	A AS
		( -- [1] selezione dei job dell'istanza principale
		 SELECT
			B.name AS nome_job
			,A.run_date
  
  			,CAST(
  					STUFF(STUFF(RIGHT('000000' + CAST(A.run_time AS VARCHAR(6)), 6), 3, 0, ':'), 6, 0, ':')
  					AS TIME
  				 ) AS run_time
  
  			,CAST(
  					STUFF(STUFF(RIGHT('000000' + CAST(A.run_duration AS VARCHAR(6)), 6), 3, 0, ':'), 6, 0, ':')
  					AS TIME
  				 ) AS run_duration
  
  			,CASE 
  				WHEN A.server = '{{ISTANZA_PRINCIPALE}}' THEN '{{IP_PRINCIPALE}}' ELSE '{{IP_SECONDARIA}}' END  AS istanza
  
  			,CAST(B.date_created AS DATE)  AS date_created
  			,CAST(B.date_modified AS DATE) AS data_modifica

		 FROM msdb.dbo.sysjobhistory AS A 
		 LEFT JOIN msdb.dbo.sysjobs AS B ON A.job_id = B.job_id
		 WHERE 
		 step_id = 0 -- step che mostra i dati totali del job invece dei dati del singolo step
		 AND  DATEADD(
	 					SECOND, 
	 					A.run_time % 100 +                  -- secondi
	 					(A.run_time / 100 % 100) * 60 +     -- minuti
	 					(A.run_time / 10000) * 3600,        -- ore
	 					CAST(CAST(A.run_date AS CHAR(8)) AS DATETIME)
	 				) >= DATEADD(HOUR, -24, GETDATE())
	 
	 
		 UNION 
	 
		 -- [2] selezione dei job dell'istanza secondaria
		 SELECT 
	 		 B.name AS nome_job
	 		,A.run_date
	 
	 		,CAST(
	 				STUFF(STUFF(RIGHT('000000' + CAST(A.run_time AS VARCHAR(6)), 6), 3, 0, ':'), 6, 0, ':')
	 				AS TIME
	 			 ) AS run_time
	 
	 		,CAST(
	 				STUFF(STUFF(RIGHT('000000' + CAST(A.run_duration AS VARCHAR(6)), 6), 3, 0, ':'), 6, 0, ':')
	 				AS TIME
	 			 ) AS run_duration
	 
	 		,CASE 
	 			WHEN A.server = '{{ISTANZA_PRINCIPALE}}' THEN '{{IP_PRINCIPALE}}' ELSE '{{IP_SECONDARIA}}' END  AS istanza
	 
	 		,CAST(B.date_created AS DATE)  AS date_created
	 		,CAST(B.date_modified AS DATE) AS data_modifica
	 
		 FROM [{{IP_SECONDARIA}}].msdb.dbo.sysjobhistory AS A
		 LEFT JOIN [{{IP_SECONDARIA}}].msdb.dbo.sysjobs AS B ON A.job_id = B.job_id
		 WHERE 
	 			DATEADD(
	 						SECOND, 
	 						A.run_time % 100 +                  -- secondi
	 						(A.run_time / 100 % 100) * 60 +     -- minuti
	 						(A.run_time / 10000) * 3600,        -- ore
	 						CAST(CAST(A.run_date AS CHAR(8)) AS DATETIME)
	 					 ) >= DATEADD(HOUR, -24, GETDATE())
	 		AND	step_id = 0 -- step che mostra i dati totali del job invece dei dati del singolo step
	 
		 UNION
	 
		 -- [3] selezione dei job senza step_id = 0 ma che comunque hanno girato nell'istanza secondaria (tipicamente job con passaggio 'Rilancio_Job')
		 SELECT 
	 			 B.name AS nome_job
	 
	 			,A.run_date
	 
	 			,CAST(
	 					STUFF(STUFF(RIGHT('000000' + CAST(A.run_time AS VARCHAR(6)), 6), 3, 0, ':'), 6, 0, ':')
	 					AS TIME
	 				 ) AS run_time
	 
	 			,CAST(
	 					STUFF(STUFF(RIGHT('000000' + CAST(A.run_duration AS VARCHAR(6)), 6), 3, 0, ':'), 6, 0, ':')
	 					AS TIME
	 				 ) AS run_duration
	 
	 			,CASE 
	 				WHEN A.server = '{{ISTANZA_PRINCIPALE}}' THEN '{{IP_PRINCIPALE}}' ELSE '{{IP_SECONDARIA}}' END  AS istanza
	 
	 			,CAST(B.date_created AS DATE)  AS date_created
	 			,CAST(B.date_modified AS DATE) AS data_modifica
	 
	 		FROM [{{IP_SECONDARIA}}].msdb.dbo.sysjobhistory AS A
	 		LEFT JOIN [{{IP_SECONDARIA}}].msdb.dbo.sysjobs AS B ON A.job_id = B.job_id
	 		WHERE B.name IN 
	 
	 
	 			(
	 				-- Selezione di tutti gli Job che hanno compilato lo step_id 0, che rileva il completamento del job (con tempistiche totali), 
	 				-- a differenza dei job rilanciati di continuo che non hanno compilato lo step_id 0
	 				SELECT 
	 					DISTINCT (B.name ) AS nome_job
	 				FROM [{{IP_SECONDARIA}}].msdb.dbo.sysjobhistory AS A
	 				LEFT JOIN [{{IP_SECONDARIA}}].msdb.dbo.sysjobs  AS B 
	 				ON A.job_id = B.job_id
	 				WHERE 
	 					DATEADD(
	 									SECOND, 
	 									A.run_time % 100 + /*secondi*/ (A.run_time / 100 % 100) * 60 + /* minuti*/ (A.run_time / 10000) * 3600 /* ore */, 
	 									CAST(CAST(A.run_date AS CHAR(8)) AS DATETIME)
	 								 ) >= DATEADD(HOUR, - 24, GETDATE())
	 
	 				EXCEPT
	 
	 				SELECT 	 
	 					DISTINCT (B.name ) AS nome_job
	 				FROM [{{IP_SECONDARIA}}].msdb.dbo.sysjobhistory AS A
	 				LEFT JOIN [{{IP_SECONDARIA}}].msdb.dbo.sysjobs  AS B 
	 				ON A.job_id = B.job_id
	 				WHERE 
	 					step_id IN (0) 
	 					AND  DATEADD(
	 									SECOND, 
	 									A.run_time % 100 + /*secondi*/ (A.run_time / 100 % 100) * 60 + /* minuti*/ (A.run_time / 10000) * 3600 /* ore */, 
	 									CAST(CAST(A.run_date AS CHAR(8)) AS DATETIME)
	 								 ) >= DATEADD(HOUR, - 24, GETDATE())
	 
	 		  
	 			) 
	 
	 
		 UNION

		 -- [4] selezione dei job senza step_id = 0 ma che hanno girato nell'istanza principale (tipicamente job con passaggio 'Rilancio_Job'
		 SELECT 
	 			 B.name AS nome_job
	 
	 			,A.run_date
	 
	 			,CAST(
	 					STUFF(STUFF(RIGHT('000000' + CAST(A.run_time AS VARCHAR(6)), 6), 3, 0, ':'), 6, 0, ':')
	 					AS TIME
	 				 ) AS run_time
	 
	 			,CAST(
	 					STUFF(STUFF(RIGHT('000000' + CAST(A.run_duration AS VARCHAR(6)), 6), 3, 0, ':'), 6, 0, ':')
	 					AS TIME
	 				 ) AS run_duration
	 
	 			,CASE 
	 				WHEN A.server = '{{ISTANZA_PRINCIPALE}}' THEN '{{IP_PRINCIPALE}}' ELSE '{{IP_SECONDARIA}}' END  AS istanza
	 
	 			,CAST(B.date_created AS DATE)  AS date_created
	 			,CAST(B.date_modified AS DATE) AS data_modifica
	 
		 FROM msdb.dbo.sysjobhistory AS A
		 LEFT JOIN msdb.dbo.sysjobs AS B ON A.job_id = B.job_id
		 WHERE B.name IN 
			(
				-- Selezione di tutti gli Job che hanno compilato lo step_id 0, che rileva il completamento del job (con tempistiche totali), 
				 -- a differenza dei job rilanciati di continuo che non hanno compilato lo step_id 0
				SELECT 
					DISTINCT (B.name ) AS nome_job
				FROM msdb.dbo.sysjobhistory AS A
				LEFT JOIN msdb.dbo.sysjobs  AS B 
				ON A.job_id = B.job_id
				WHERE 
					DATEADD(
									SECOND, 
									A.run_time % 100 + /*secondi*/ (A.run_time / 100 % 100) * 60 + /* minuti*/ (A.run_time / 10000) * 3600 /* ore */, 
									CAST(CAST(A.run_date AS CHAR(8)) AS DATETIME)
								 ) >= DATEADD(HOUR, - 24, GETDATE())
		
				EXCEPT
		
				SELECT 
					DISTINCT (B.name ) AS nome_job
				FROM msdb.dbo.sysjobhistory AS A
				LEFT JOIN msdb.dbo.sysjobs  AS B 
				ON A.job_id = B.job_id
				WHERE 
					step_id IN (0) 
					AND  DATEADD(
									SECOND, 
									A.run_time % 100 + /*secondi*/ (A.run_time / 100 % 100) * 60 + /* minuti*/ (A.run_time / 10000) * 3600 /* ore */, 
									CAST(CAST(A.run_date AS CHAR(8)) AS DATETIME)
								 ) >= DATEADD(HOUR, - 24, GETDATE())
		
			) 


		) 

		-- Cte B che aggiunge alla A una colonna che rileva i duplicati
		,B AS
			(
			 SELECT 
				ROW_NUMBER() OVER(PARTITION BY nome_job ORDER BY nome_job) AS dupl,
				*
			 FROM A
			) 
		
		-- Cte che seleziona i nomi dei job ripetitivi per successive lavorazioni
		,C AS
			(
			 SELECT 
				DISTINCT nome_job
			 FROM B 
			 WHERE dupl > 1
			) 

		-- Cte che seleziona tutti i campi dei job non ripetitivi
		,D AS
			(
			 SELECT 
				nome_job,
				istanza,
				run_date AS giorno,
				run_time AS orario_inizio,
				run_duration AS durata,
				data_modifica
			 FROM B 
			 WHERE nome_job NOT IN (SELECT * FROM C)
			) 

		-- Selezione tutti i campi dei job ripetitivi, con l'aggiunta di una colonna che fa da indice che ordina le esecuzioni per orario 
		-- In modo che successivamente venga selezionata solo la riga di inizio del job
		,E AS
			(
			 SELECT  ROW_NUMBER() OVER (PARTITION BY nome_job,istanza ORDER BY run_time DESC) AS ordine_orario_esecuzioni,
			   nome_job,
			   istanza,
			   run_date     AS giorno, 
			   run_time     AS orario_inizio,
			   run_duration AS durata,
			   data_modifica
			 FROM B  
			 WHERE nome_job IN (SELECT * FROM C)
			) 

		-- Unione dei Job ripetitivi e singoli 
		,F AS
			(
			 SELECT 
				nome_job,
				istanza,
				giorno, 
				orario_inizio,
				durata,
				data_modifica,
				ripetitivo = 1
			 FROM E 
			 WHERE ordine_orario_esecuzioni = 1 

			 UNION

			 SELECT 
			   nome_job,
			   istanza,
			   giorno, 
			   orario_inizio,
			   durata,
			   data_modifica,
			   ripetitivo = 0 
			 FROM D 
			)

	INSERT INTO JOB_LOG
	SELECT 
		nome_job,
		istanza,
		giorno, 
		orario_inizio,
		durata,
		data_modifica,
		ripetitivo,
	
		id_importazione = (select max(id_importazione) + 1 from job_log)  
	FROM F 
	ORDER BY ripetitivo, giorno DESC, orario_inizio DESC
GO
