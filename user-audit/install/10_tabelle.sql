-- ============================================================
-- Script       : 10_tabelle.sql
-- Modulo       : user-audit
-- Scopo        : Crea la tabella dbo.AUDIT_UTENTI, storico SCD2 di login,
--                ruoli e permessi espliciti delle due istanze, con due indici
--                per le ricerche per login e per database.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : database dbSERVER_MONITOR (common/install).
-- Effetti      : crea dbo.AUDIT_UTENTI e i suoi indici se la tabella non
--                esiste; se esiste non modifica nulla.
-- ============================================================

USE dbSERVER_MONITOR;
GO

IF OBJECT_ID(N'dbo.AUDIT_UTENTI', N'U') IS NULL
BEGIN

    CREATE TABLE dbo.AUDIT_UTENTI
        (
            -- Chiave tecnica
             id_audit              INT           IDENTITY(1,1)  NOT NULL

            -- Login a livello istanza
            ,source_instance       NVARCHAR(128)                NOT NULL CONSTRAINT df_audit_utenti_source_instance DEFAULT ('')
            ,server_login          NVARCHAR(128)                NOT NULL
            ,login_type            NVARCHAR(60)                 NOT NULL
            ,is_disabled           BIT                          NOT NULL
            ,default_database      NVARCHAR(128)                NOT NULL
            ,create_date_login     DATETIME                     NOT NULL
            ,modify_date_login     DATETIME                     NOT NULL

            -- Ruolo a livello istanza
            ,server_role           NVARCHAR(128)                NOT NULL

            -- Permessi espliciti a livello server
            ,server_permission     NVARCHAR(MAX)                NOT NULL CONSTRAINT df_audit_utenti_server_perm    DEFAULT ('N/A')

            -- Mapping database
            ,database_name         NVARCHAR(128)                NOT NULL
            ,db_user               NVARCHAR(128)                NOT NULL
            ,db_user_type          NVARCHAR(60)                 NOT NULL
            ,default_schema        NVARCHAR(128)                NOT NULL

            -- Ruolo nel database
            ,db_role               NVARCHAR(128)                NOT NULL

            -- Permessi espliciti a livello database e oggetto
            ,db_permission         NVARCHAR(MAX)                NOT NULL CONSTRAINT df_audit_utenti_db_perm        DEFAULT ('N/A')
            ,object_permission     NVARCHAR(MAX)                NOT NULL CONSTRAINT df_audit_utenti_object_perm    DEFAULT ('N/A')

            -- Metadati SCD2
            ,data_inizio_validita  DATETIME                     NOT NULL
            ,data_fine_validita    DATETIME                         NULL
            ,is_current            BIT                          NOT NULL  CONSTRAINT df_audit_utenti_is_current    DEFAULT (1)
            ,data_inserimento      DATETIME                     NOT NULL  CONSTRAINT df_audit_utenti_data_ins      DEFAULT (GETDATE())

            -- Chiave primaria tecnica
            ,CONSTRAINT pk_AUDIT_UTENTI PRIMARY KEY CLUSTERED (id_audit)
        );

        -- Indice per ricerche per login corrente
        CREATE NONCLUSTERED INDEX ix_AUDIT_UTENTI_login_current
        ON dbo.AUDIT_UTENTI (server_login, is_current)
        INCLUDE (database_name, server_role, db_role);

        -- Indice per ricerche per database corrente
        CREATE NONCLUSTERED INDEX ix_AUDIT_UTENTI_database_current
        ON dbo.AUDIT_UTENTI (database_name, is_current)
        INCLUDE (server_login, db_role);

END;
GO
