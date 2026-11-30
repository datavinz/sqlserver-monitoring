-- ============================================================
-- Script       : 32_dbo.Delete_Dupl_Audits.sql
-- Modulo       : server-audit
-- Scopo        : Step 3 del job AUDIT_TRASFERIMENTO. In un'unica transazione
--                elimina da dbo.AUDITS le righe uguali in tutte e otto le colonne
--                di audit, tenendone una, con event_time dal giorno precedente in
--                poi.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.AUDITS (20_tabelle.sql); profilo di Database Mail.
-- Effetti      : cancella righe da dbo.AUDITS. In caso di errore: rollback, mail
--                di errore, rilancio dell'errore.
-- Note         : il limite si calcola in UTC (SYSUTCDATETIME), come event_time:
--                la finestra parte dalla mezzanotte UTC del giorno precedente. I
--                parametri servono solo al testo della mail.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Delete_Dupl_Audits 
@NomeObject			NVARCHAR(100) = 'Procedura: Delete_Dupl_Audits | Database: dbSERVER_MONITOR',		
@P_Subject			NVARCHAR(255) = 'FAILED: JOB [AUDIT_TRASFERIMENTO] STEP [3]',		
@Istanza            NVARCHAR(50)  = '{{IP_PRINCIPALE}}',									
@Passaggio          NVARCHAR(50)  = 'Exec_sp_dbo_Delete_Dupl_Audit'				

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

					;WITH A AS 
                            (
                                SELECT
                                    DUPL = ROW_NUMBER() OVER (
                                            PARTITION BY [event_time],[action_id],[succeeded],[session_id],
                                                            [server_principal_name],[database_name],[object_name],[statement]
                                            ORDER BY [event_time]
                                        ),
                                    *
                                FROM dbSERVER_MONITOR.dbo.audits
                                WHERE event_time >= CONVERT(date, DATEADD(day, -1, SYSUTCDATETIME()))
                            )
                    DELETE
                    FROM A
                    WHERE DUPL > 1;
						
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
				+ @ErrMsg 
	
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
