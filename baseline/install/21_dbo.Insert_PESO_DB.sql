-- ============================================================
-- Script       : 21_dbo.Insert_PESO_DB.sql
-- Modulo       : baseline
-- Scopo        : Registra il peso giornaliero di ogni database (file dati e log)
--                in dbo.PESO_DB e calcola il peso del giorno precedente.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.PESO_DB (10_tabelle.sql); profilo di Database Mail.
-- Effetti      : inserisce le righe del giorno e aggiorna GB_PRECEDENTE. In caso
--                di errore: rollback, mail di errore, rilancio dell'errore.
-- Note         : step 2 del job CHECK_DAILY.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Insert_PESO_DB
AS
SET XACT_ABORT, NOCOUNT ON; 
BEGIN						

	-- start try ---------------------------------------------------------------------------------------------------------
	BEGIN TRY
	BEGIN TRANSACTION

			
			INSERT INTO dbSERVER_MONITOR.dbo.PESO_DB 
				SELECT 
					nome = DB_NAME(mf.database_id),
					tipo_file = mf.type_desc,
					GB = 
						CASE 
							WHEN mf.database_id = DB_ID('tempdb') THEN
								SUM(vfs.size_on_disk_bytes) / 1024.0 / 1024 / 1024 -- Converte byte in GB
							ELSE
								SUM(mf.size) * 8.0 / 1024 / 1024 -- Converte pagine in GB
						END,
					DT = GETDATE(),
					GB_PRECEDENTE = NULL
				FROM sys.master_files mf
				LEFT JOIN sys.dm_io_virtual_file_stats(NULL, NULL) vfs
					ON mf.database_id = vfs.database_id AND mf.file_id = vfs.file_id
				GROUP BY mf.database_id, mf.type_desc


				-- Calcolo e aggiornamento del peso precedente
				;WITH 
				A AS 
				  (
					SELECT 
						ID,
						nome,
						tipo_file,
						GB,
						DT,
						GB_PRECEDENTE = LAG(GB) OVER (PARTITION BY nome, tipo_file ORDER BY DT)
					FROM dbSERVER_MONITOR.dbo.PESO_DB
				  )
				UPDATE dbSERVER_MONITOR.dbo.PESO_DB SET GB_PRECEDENTE = A.GB_PRECEDENTE
				FROM dbSERVER_MONITOR.dbo.PESO_DB AS B
				JOIN A
				ON B.ID = A.ID;


	COMMIT TRANSACTION
	END TRY
	-- end try ---------------------------------------------------------------------------------------------------------

	-- start catch -----------------------------------------------------------------------------------------------------

	BEGIN CATCH
				IF @@TRANCOUNT > 0 
				ROLLBACK TRANSACTION;


					-- Estrazione informazioni errori 
					DECLARE 
							@errmsg		 NVARCHAR(4000)	= error_message(),
							@errseverity INT			= error_severity() ,
							@errstate	 INT			= error_state(),
							@errnr		 INT			= error_number(),
							@errproc	 SYSNAME		= error_procedure(),
							@errline	 INT			= error_line();
           
					
					-- Compilazione messaggio di errore
				    IF @errmsg NOT LIKE '***%'
					BEGIN
					  SELECT 
						@errmsg = '*** ' 
						+ coalesce(quotename(@errproc), '<dynamic SQL>') 
						+ ', Line ' + ltrim(str(@errline)) 
						+ '. Error_nr. ' 
						+ ltrim(str(@errnr)) 
						+ ': ' + @errmsg
					END

			
					-- In caso di notifica per procedure inserita in un job ****
					
					-- Variabili Mail
					DECLARE 
						@nomeScriptProc		NVARCHAR(100) = 'Insert_Peso_DB',	
						@DT					NVARCHAR(50)  = CONVERT(NVARCHAR, GETDATE(), 120),	
						@P_Subject			NVARCHAR(255) = 'Job Fallito: [PESO_DB]',
						@P_Body				NVARCHAR(MAX);


					-- Compilazione del corpo dell'email
					SET @P_Body = 
						  'Riscontrato un errore nel processo.' + CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10) 
						+ 'nome Object: ' + @nomeScriptProc		+ CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10) 
						+ 'Data e Ora dell''Errore: ' + @DT		+ CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10) 
						+ 'Passaggio Job: [PESO_DB]'			+ CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10) 
						+ 'Istanza: ' + @@SERVERNAME			+ CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10) 
						+ @errmsg 


					-- Invio email
					EXEC msdb.dbo.sp_send_dbmail
						@profile_name	= '{{PROFILO_MAIL}}',										    /* Profilo Mail */			
						@recipients		= '{{EMAIL_UTENTE}}; {{EMAIL_UTENTE_2}}',	    /* Destinatario*/
						@body			= @P_Body,												/* Testo */		
						@subject		= @P_Subject;											/* Oggetto */

					
			
					;THROW -- RILANCIO ERRORE
	END CATCH
	-- end catch -----------------------------------------------------------------------------------------------------
	
END
GO
