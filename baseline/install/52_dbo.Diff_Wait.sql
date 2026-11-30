-- ============================================================
-- Script       : 52_dbo.Diff_Wait.sql
-- Modulo       : baseline
-- Scopo        : Confronta le attese di oggi con quelle di 7 e 30 giorni prima e
--                segnala il degrado (tempo medio piu' che raddoppiato).
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.WAITSTATS alimentata da dbo.Insert_WaitStats.
-- Effetti      : nessuno: sola lettura.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Diff_Wait
 AS
 BEGIN
	SET NOCOUNT ON;

	WITH 
	-- CTE A - Dati di oggi
	A AS (
			SELECT 
				 WAIT_TYPE
				,WAIT_TIME_TOT_OGGI     = WAIT_TIME_TOT
				,ESECUZIONI_WAIT_OGGI   = ESECUZIONI_WAIT
				,WAIT_TIME_AVG_OGGI     = WAIT_TIME_AVG
			FROM dbo.WAITSTATS
			WHERE DT = CONVERT(DATE, GETDATE())
		 )

	-- CTE B - Dati di 7 giorni fa
	,B AS (
			SELECT 
				 WAIT_TYPE
				,WAIT_TIME_TOT_7GG     = WAIT_TIME_TOT
				,ESECUZIONI_WAIT_7GG   = ESECUZIONI_WAIT
				,WAIT_TIME_AVG_7GG     = WAIT_TIME_AVG
			FROM dbo.WAITSTATS
			WHERE DT = DATEADD(DAY, -7, CONVERT(DATE, GETDATE()))
		  )

	-- CTE C - Dati di 30 giorni fa
	,C AS (
			SELECT 
				 WAIT_TYPE
				,WAIT_TIME_TOT_30GG     = WAIT_TIME_TOT
				,ESECUZIONI_WAIT_30GG   = ESECUZIONI_WAIT
				,WAIT_TIME_AVG_30GG     = WAIT_TIME_AVG
			FROM dbo.WAITSTATS
			WHERE DT = DATEADD(DAY, -30, CONVERT(DATE, GETDATE()))
		  )

	-- CTE D - Analisi delle differenze e calcolo degrado
	,D AS (
			SELECT 
				 A.WAIT_TYPE

				-- Valori attuali
				,WAIT_TIME_TOT_OGGI       = A.WAIT_TIME_TOT_OGGI
				,ESECUZIONI_WAIT_OGGI     = A.ESECUZIONI_WAIT_OGGI
				,WAIT_TIME_AVG_OGGI       = A.WAIT_TIME_AVG_OGGI

				-- Valori -7 giorni
				,WAIT_TIME_TOT_7GG        = B.WAIT_TIME_TOT_7GG
				,ESECUZIONI_WAIT_7GG      = B.ESECUZIONI_WAIT_7GG
				,WAIT_TIME_AVG_7GG        = B.WAIT_TIME_AVG_7GG

				-- Variazioni settimanali
				,DIFF_WAIT_TIME_TOT_7GG             = A.WAIT_TIME_TOT_OGGI - ISNULL(B.WAIT_TIME_TOT_7GG, 0)

				,DIFF_WAIT_ESECUZIONI_7GG           = A.ESECUZIONI_WAIT_OGGI - ISNULL(B.ESECUZIONI_WAIT_7GG, 0)

				-- Variazioni assoluto settimanale sul tempo medio d’attesa = media odierna - media di 7gg fa
				,DIFF_WAIT_TIME_AVG_7GG = 
								CASE 
									WHEN A.ESECUZIONI_WAIT_OGGI - ISNULL(B.ESECUZIONI_WAIT_7GG, 0) > 0
									THEN 
										(A.WAIT_TIME_TOT_OGGI - ISNULL(B.WAIT_TIME_TOT_7GG, 0)) * 1.0 / 
										NULLIF(A.ESECUZIONI_WAIT_OGGI - ISNULL(B.ESECUZIONI_WAIT_7GG, 0), 0)
									ELSE NULL 
								END

				-- Variazione percentuale settimanale sul tempo medio d’attesa
				,DIFF_PERC_WAIT_TIME_AVG_7GG = 
								CASE 
									WHEN ISNULL(B.WAIT_TIME_AVG_7GG, 0) > 0
									THEN ROUND((A.WAIT_TIME_AVG_OGGI - B.WAIT_TIME_AVG_7GG) * 100.0 / B.WAIT_TIME_AVG_7GG, 2)
									ELSE NULL
								END

				-- Degrado settimanale: il tempo medio d’attesa è più che raddoppiato rispetto a 7gg fa?
				,DEGRADO_7GG = 
								CASE 
									WHEN ISNULL(B.WAIT_TIME_AVG_7GG, 0) > 0
										 AND A.WAIT_TIME_AVG_OGGI > 2 * B.WAIT_TIME_AVG_7GG
									THEN 'Si'
									ELSE 'No'
								END

				-- Valori -30 giorni
				,WAIT_TIME_TOT_30GG       = C.WAIT_TIME_TOT_30GG
				,ESECUZIONI_WAIT_30GG     = C.ESECUZIONI_WAIT_30GG
				,WAIT_TIME_AVG_30GG       = C.WAIT_TIME_AVG_30GG

				-- Variazioni mensili
				,DIFF_WAIT_TIME_TOT_30GG            = A.WAIT_TIME_TOT_OGGI - ISNULL(C.WAIT_TIME_TOT_30GG, 0)

				,DIFF_WAIT_ESECUZIONI_30GG          = A.ESECUZIONI_WAIT_OGGI - ISNULL(C.ESECUZIONI_WAIT_30GG, 0)

				-- Variazione assoluto mensile sul tempo medio d’attesa = media odierna - media di 30gg fa
				,DIFF_WAIT_TIME_AVG_30GG  = 
								CASE 
									WHEN A.ESECUZIONI_WAIT_OGGI - ISNULL(C.ESECUZIONI_WAIT_30GG, 0) > 0
									THEN 
										(A.WAIT_TIME_TOT_OGGI - ISNULL(C.WAIT_TIME_TOT_30GG, 0)) * 1.0 / 
										NULLIF(A.ESECUZIONI_WAIT_OGGI - ISNULL(C.ESECUZIONI_WAIT_30GG, 0), 0)
									ELSE NULL 
								END

				-- Variazione percentuale mensile sul tempo medio d’attesa
				,DIFF_PERC_WAIT_TIME_AVG_30GG = 
								CASE 
									WHEN ISNULL(C.WAIT_TIME_AVG_30GG, 0) > 0
									THEN ROUND(
												(A.WAIT_TIME_AVG_OGGI - C.WAIT_TIME_AVG_30GG) * 100.0 
									            / C.WAIT_TIME_AVG_30GG, 2
											  )
									ELSE NULL
								END

				-- Degrado mensile: il tempo medio d’attesa è più che raddoppiato rispetto a 30gg fa
				,DEGRADO_30GG = 
					CASE 
						WHEN ISNULL(C.WAIT_TIME_AVG_30GG, 0) > 0
							 AND A.WAIT_TIME_AVG_OGGI > 2 * C.WAIT_TIME_AVG_30GG
						THEN 'Si'
						ELSE 'No'
					END

			FROM A
			LEFT JOIN B ON A.WAIT_TYPE = B.WAIT_TYPE
			LEFT JOIN C ON A.WAIT_TYPE = C.WAIT_TYPE
		 )

	SELECT 
		 WAIT_TYPE
		,DEGRADO_7GG
		,DEGRADO_30GG

		-- 7 giorni
		,DIFF_WAIT_TIME_TOT_7GG
		,DIFF_WAIT_ESECUZIONI_7GG
		,DIFF_WAIT_TIME_AVG_7GG			= ROUND(CAST(DIFF_WAIT_TIME_AVG_7GG AS NUMERIC(38,2)), 2, 1)
		,DIFF_PERC_WAIT_TIME_AVG_7GG	= ROUND(CAST(DIFF_PERC_WAIT_TIME_AVG_7GG AS NUMERIC(38,2)), 2, 1)

		-- 30 giorni
		,DIFF_WAIT_TIME_TOT_30GG
		,DIFF_WAIT_ESECUZIONI_30GG
		,DIFF_WAIT_TIME_AVG_30GG			= ROUND(CAST(DIFF_WAIT_TIME_AVG_30GG AS NUMERIC(38,2)), 2, 1)
		,DIFF_PERC_WAIT_TIME_AVG_30GG		= ROUND(CAST(DIFF_PERC_WAIT_TIME_AVG_30GG AS NUMERIC(38,2)), 2, 1)

	FROM D
	-- WHERE DEGRADO_7GG = 'Si' OR DEGRADO_30GG = 'Si'

 END
GO
