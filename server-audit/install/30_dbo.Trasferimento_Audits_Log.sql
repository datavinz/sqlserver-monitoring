-- ============================================================
-- Script       : 30_dbo.Trasferimento_Audits_Log.sql
-- Modulo       : server-audit
-- Scopo        : Step 1 del job AUDIT_TRASFERIMENTO. In un'unica transazione
--                legge con sys.fn_get_audit_file tutti i file .sqlaudit della
--                cartella dell'audit e ne inserisce gli eventi in dbo.AUDITS.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.AUDITS (20_tabelle.sql); Server Audit AuditPrincipale;
--                profilo di Database Mail.
-- Effetti      : inserisce righe in dbo.AUDITS. In caso di errore: rollback, mail
--                di errore, rilancio dell'errore.
-- Note         : legge ogni volta anche il file che SQL Server sta scrivendo: i
--                suoi eventi rientrano al giro successivo e li toglie lo step 3.
--                Se non ci sono eventi da leggere non inserisce nulla e termina
--                senza errore (giro vuoto). I parametri servono solo al testo
--                della mail.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER   PROCEDURE [dbo].[Trasferimento_Audits_Log] 
@NomeObject			NVARCHAR(100) = 'Procedura: Trasferimento_Audits_Log | Database: dbSERVER_MONITOR',		    
@P_Subject			NVARCHAR(255) = 'FAILED: JOB [AUDIT_TRASFERIMENTO] STEP [1]',		
@Istanza            NVARCHAR(50)  = '{{IP_PRINCIPALE}}',									
@Passaggio          NVARCHAR(50)  = 'Exec_sp_dbo_Trasferimento_Audit_Log'					

AS
  SET XACT_ABORT, NOCOUNT ON  
  BEGIN 
  
	-- ===================================================================================================================
    -- SEZIONE TRY: Esegue il codice principale con gestione transazioni  
    BEGIN TRY 
        -- Attivazione TRANSACTION
        BEGIN TRANSACTION  

			-- ===========================================================================================
            -- Controllo degli errori di compilazione con gli oggetti presenti nello script:  
			 IF EXISTS  (SELECT 1 
			             FROM dbSERVER_MONITOR.sys.tables t 
						 INNER JOIN dbSERVER_MONITOR.sys.schemas s 
			             ON t.schema_id = s.schema_id 
						 WHERE t.name = 'AUDITS' AND s.name = 'dbo'
						)
			   
				 BEGIN

						-- SQL Server Audit scrive su file .sqlaudit nella cartella {{DRIVE_AUDIT}}\.
						-- Qui avviene il travaso degli eventi dai file di SQL Server Audit presenti su {{DRIVE_AUDIT}}\* dentro la tabella dbo.audits
						-- La funzione sys.fn_get_audit_file legge gli eventi dai file presenti.
						-- La finalità principale è NON aumentare lo spazio occupato sul disco D:, liberandolo dopo ogni caricamento
						-- Tabella dbo.audits con schema compatibile con le colonne lette.

                            INSERT INTO dbSERVER_MONITOR.dbo.audits 
                                (
                                    event_time, 
                                    action_id, 
                                    succeeded, 
                                    session_id,
                                    server_principal_name, 
                                    database_name, 
                                    object_name, 
                                    statement
                                )
                            SELECT 
                                event_time, 
                                action_id, 
                                succeeded, 
                                session_id,
                                server_principal_name, 
                                database_name, 
                                object_name, 
                                statement
                            FROM sys.fn_get_audit_file (N'{{DRIVE_AUDIT}}\*', DEFAULT, DEFAULT)
						
				 END  
             ELSE  
			 BEGIN  
				-- Questo evita gli errori di compilazione se la tabella/e non esiste  
				RAISERROR('TABELLA non trovata.', 16, 1);  
			 END  		 
			-- ===========================================================================================
       
        -- Commit finale se la procedura usa transazioni  
        COMMIT TRANSACTION;  
    END TRY  

    -- SEZIONE CATCH: Gestione dell'errore  
    BEGIN CATCH  
        -- In caso di errore, rollback della transazione (se aperta)
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;  

        -- Estrazione informazioni dell'errore  
        DECLARE  
            @ErrMsg NVARCHAR(4000) = ERROR_MESSAGE(), @ErrSev INT = ERROR_SEVERITY(), @ErrState INT = ERROR_STATE(),  
            @ErrNr INT = ERROR_NUMBER(),  @ErrProc SYSNAME = ERROR_PROCEDURE(), @ErrLine INT = ERROR_LINE();  

        -- Compilazione messaggio di errore dettagliato  
        IF @ErrMsg NOT LIKE '*%'  
            BEGIN  
                SELECT  
                    @ErrMsg = '* ' + COALESCE(QUOTENAME(@ErrProc), '<dynamic SQL>') + ', Line ' + LTRIM(STR(@ErrLine))  
                    + '. Error_nr. ' + LTRIM(STR(@ErrNr)) + ': ' + @ErrMsg;  
            END  


        BEGIN 

		DECLARE 
            @DT	NVARCHAR(50)  = CONVERT(NVARCHAR, GETDATE(), 120),
			@P_Body				NVARCHAR(MAX);

			SET @P_Subject = @P_Subject + ' ' + @Istanza
			SET @P_Body = 
				  'Riscontrato un errore nel processo.' + CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10) 
				+ 'Nome Object: ' + @NomeObject			+ CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10) 
				+ 'Data e Ora dell''Errore: ' + @DT		+ CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10) 
				+ 'Passaggio Job: '	+ @Passaggio    	+ CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10) 
				+ 'Istanza: ' + @Istanza				+ CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10) 
				+ @errmsg 
	
			-- Invio email
			EXEC msdb.dbo.sp_send_dbmail
				@profile_name	= '{{PROFILO_MAIL}}',										    /* Profilo Mail */			
				@recipients		= '{{EMAIL_UTENTE}}; {{EMAIL_UTENTE_2}}',	    /* Destinatario*/
				@body			= @P_Body,												/* Testo */		
				@subject		= @P_Subject;											/* Oggetto */
		END  	  		
       ;THROW  
    END CATCH;  
END
GO
