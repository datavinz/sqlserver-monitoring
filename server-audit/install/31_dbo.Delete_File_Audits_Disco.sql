-- ============================================================
-- Script       : 31_dbo.Delete_File_Audits_Disco.sql
-- Modulo       : server-audit
-- Scopo        : Step 2 del job AUDIT_TRASFERIMENTO. Abilita xp_cmdshell, cancella
--                i file .sqlaudit della cartella dell'audit con DEL /Q e riporta
--                xp_cmdshell e show advanced options al valore di partenza, anche
--                in caso di errore.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : esecuzione come sysadmin (sp_configure, xp_cmdshell); profilo di
--                Database Mail.
-- Effetti      : se xp_cmdshell e' disattivato, abilita le due opzioni per la
--                durata della procedura e poi le riporta al valore di partenza;
--                cancella file. In caso di errore: mail di errore e rilancio
--                dell'errore.
-- Note         : il DEL non distingue i file gia' letti: il file in scrittura e'
--                aperto da SQL Server e di norma resta. L'esito del DEL non e'
--                controllato. Senza eventi nella cartella non cancella nulla e
--                termina senza errore (giro vuoto). Le opzioni si cambiano fuori
--                dalla transazione, perche' RECONFIGURE non e' ammesso dentro.
--                I parametri servono solo al testo della mail.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Delete_File_Audits_Disco 
@NomeObject			NVARCHAR(100) = 'Procedura: Delete_File_Audits_Disco | Database: dbSERVER_MONITOR',		
@P_Subject			NVARCHAR(255) = 'FAILED: JOB [AUDIT_TRASFERIMENTO] STEP [2]',		
@Istanza            NVARCHAR(50)  = '{{IP_PRINCIPALE}}',									
@Passaggio          NVARCHAR(50)  = 'Exec_sp_dbo_Delete_File_Audit_Disco'		 		

AS
  SET XACT_ABORT, NOCOUNT ON  
  BEGIN 

    -- Valori di partenza delle due opzioni: alla fine si ripristinano questi,
    -- anche in caso di errore, invece di riportarle sempre a 0
    DECLARE
         @advanced_iniziale INT = (SELECT CAST(value_in_use AS INT) FROM sys.configurations WHERE name = N'show advanced options')
        ,@cmdshell_iniziale INT = (SELECT CAST(value_in_use AS INT) FROM sys.configurations WHERE name = N'xp_cmdshell');

	-- ===================================================================================================================
    -- SEZIONE TRY: Esegue il codice principale con gestione transazioni  
    BEGIN TRY 

        -- Abilita xp_cmdshell e show advanced options per disporre l’accesso alla shell,
        -- solo se xp_cmdshell e' disattivato; fuori dalla transazione: RECONFIGURE non e' ammesso dentro
        IF @cmdshell_iniziale = 0
        BEGIN
            EXEC sp_configure 'show advanced options', 1; RECONFIGURE;
            EXEC sp_configure 'xp_cmdshell', 1;           RECONFIGURE;
        END;

        -- Attivazione TRANSACTION
        BEGIN TRANSACTION  

			-- ===========================================================================================
            -- Controllo degli errori di compilazione con gli oggetti presenti nello script:  
			 IF EXISTS  (SELECT 1 
			             FROM sys.fn_get_audit_file (N'{{DRIVE_AUDIT}}\*', DEFAULT, DEFAULT) 
						)
			   
				 BEGIN

					--     Costruisce il comando di cancellazione dei file .sqlaudit processati.
                    --     L’obiettivo è contenere la crescita del disco D: liberando spazio subito dopo il travaso.
                    DECLARE @cmd NVARCHAR(500);
                    SET @cmd = N'DEL /Q "{{DRIVE_AUDIT}}\*.sqlaudit"';  -- /Q = modalità silenziosa, nessuna conferma richiesta
					EXEC xp_cmdshell @cmd, NO_OUTPUT;
                   

						
				 END  
			-- Senza eventi nella cartella (giro vuoto) non si cancella nulla: non e' un errore
			-- ===========================================================================================
       
        -- Commit finale se la procedura usa transazioni  
        COMMIT TRANSACTION;  

       -- Riporta xp_cmdshell e show advanced options al valore di partenza
       IF @cmdshell_iniziale = 0
       BEGIN
           EXEC sp_configure 'xp_cmdshell', 0;              RECONFIGURE;
       END;

       IF @advanced_iniziale = 0
       BEGIN
           EXEC sp_configure 'show advanced options', 0;     RECONFIGURE;
       END;


    END TRY  

    -- SEZIONE CATCH: Gestione dell'errore  
    BEGIN CATCH  
        -- In caso di errore, rollback della transazione (se aperta)
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;  

        -- Ripristina i valori di partenza anche nel percorso di errore
        BEGIN TRY
            IF @cmdshell_iniziale = 0
            BEGIN
                EXEC sp_configure 'xp_cmdshell', 0;          RECONFIGURE;
            END;

            IF @advanced_iniziale = 0
            BEGIN
                EXEC sp_configure 'show advanced options', 0; RECONFIGURE;
            END;
        END TRY
        BEGIN CATCH
            -- Ignora errori di riconfigurazione nel percorso di errore
        END CATCH;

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
