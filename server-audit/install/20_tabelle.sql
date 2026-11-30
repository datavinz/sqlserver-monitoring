-- ============================================================
-- Script       : 20_tabelle.sql
-- Modulo       : server-audit
-- Scopo        : Crea le tabelle del modulo: dbo.AUDITS, con gli eventi
--                trasferiti dai file .sqlaudit e non ancora salvati dal backup, e
--                dbo.AUDIT_BACKUP_LOG, il registro dei backup giornalieri.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : database dbSERVER_MONITOR (common/install).
-- Effetti      : crea ogni tabella e i suoi indici solo se mancano; una tabella
--                esistente non viene modificata.
-- Note         : event_time e gli intervalli dei backup sono in UTC, come li
--                restituisce sys.fn_get_audit_file; il giorno del backup e' in
--                ora locale. dbo.AUDITS e' compressa (PAGE) e non ha chiave
--                primaria: indice clustered su (event_time, ID) e indice univoco
--                su ID; l'indice per la deduplica e' commentato.
--                L'indice filtrato di dbo.AUDIT_BACKUP_LOG richiede
--                QUOTED_IDENTIFIER ON nelle procedure che scrivono sulla tabella.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- ------------------------------------------------------------
-- dbo.AUDITS: eventi di audit in attesa del backup giornaliero
-- ------------------------------------------------------------

/****** Tabella sorgente ******/
IF OBJECT_ID(N'dbo.AUDITS', N'U') IS NULL
BEGIN

    CREATE TABLE dbo.AUDITS
    (
         event_time            DATETIME2(7)   NOT NULL
        ,action_id             VARCHAR(4)     NULL
        ,succeeded             BIT            NOT NULL
        ,session_id            SMALLINT       NOT NULL
        ,server_principal_name NVARCHAR(128)  NULL
        ,database_name         NVARCHAR(128)  NULL
        ,object_name           NVARCHAR(128)  NULL
        ,[statement]           NVARCHAR(4000) NULL
        ,ID                    BIGINT         IDENTITY(1,1) NOT NULL
    )
    ON [PRIMARY]
    WITH
    (
        DATA_COMPRESSION = PAGE
    )
    ;

END;
GO

/* 
================================================================================
 Obiettivo
 --------------------------------------------------------------------------------
 Ottimizzare la tabella di audit per:
  - ricercare e cancellare per intervallo temporale in modo efficiente;
  - supportare query di deduplica basate su range di date;
  - ridurre i key lookup sulle colonne più usate in SELECT/ROW_NUMBER.

 Contesto
 --------------------------------------------------------------------------------
 Tabella append-only: [dbSERVER_MONITOR].[dbo].[AUDITS]
 Colonna tecnica già presente: ID BIGINT IDENTITY
 SQL Server 2019 Standard (compressione dati disponibile).

 Linee guida
 --------------------------------------------------------------------------------
 1) Clustered index su (event_time, ID):
    - consente seek per range su event_time (filtri "da ieri", "ultimi N giorni");
    - ordinamento fisico sequenziale (append-friendly) con ID come tie-breaker;
    - velocizza purge per data.

 2) Indice univoco su ID (nonclustered):
    - chiave tecnica semplice per join/delete puntuali;
    - garantisce univocità della surrogate key.

 3) Nessun indice nonclustered su event_time con INCLUDE delle altre colonne:
    sarebbe ridondante, perche' l'indice clustered ha gia' event_time come prima
    colonna della chiave e contiene tutte le colonne della tabella.

 4) (Opzionale) Indice “pesante” per deduplica:
    - ordina secondo le colonne del PARTITION BY;
    - da creare solo se la dedup è frequente/costosa (meglio temporaneo nel job).
================================================================================
*/

/* ============================================================================
 1) CLUSTERED INDEX su (event_time, ID)
    - Motivo: range-seek su event_time, insert append-like, purge efficiente.
    - Compressione: PAGE per ridurre I/O su tabelle/indici grandi.
    - Nota: se esiste già un clustered/PK, va prima droppato o spostato.
============================================================================ */
-- Verifica e crea solo se non esiste già con lo stesso nome
IF NOT EXISTS (
    SELECT 1
    FROM sys.indexes
    WHERE object_id = OBJECT_ID(N'dbo.AUDITS')
      AND name = N'CL_AUDITS_event_time_ID'
)
BEGIN
    CREATE CLUSTERED INDEX CL_AUDITS_event_time_ID
    ON dbSERVER_MONITOR.dbo.AUDITS (event_time ASC, ID ASC)
    WITH (
        DATA_COMPRESSION = PAGE,        -- riduce I/O e dimensione
        SORT_IN_TEMPDB = ON             -- velocizza creazione se tempdb è veloce
    );
END
GO

/* ============================================================================
 2) UNIQUE NONCLUSTERED su (ID)
    - Motivo: chiave tecnica univoca per accessi puntuali (JOIN/DELETE/UPDATE).
    - Compressione: ROW (chiave stretta, utile a ridurre leggermente lo storage).
============================================================================ */
IF NOT EXISTS (
    SELECT 1
    FROM sys.indexes
    WHERE object_id = OBJECT_ID(N'dbo.AUDITS')
      AND name = N'UX_AUDITS_ID'
)
BEGIN
    CREATE UNIQUE NONCLUSTERED INDEX UX_AUDITS_ID
    ON dbSERVER_MONITOR.dbo.AUDITS (ID)
    WITH (
        DATA_COMPRESSION = ROW,
        SORT_IN_TEMPDB = ON
    );
END
GO

/* ============================================================================
 4) (OPZIONALE) NONCLUSTERED per deduplica "pesante"
    - Motivo: se la deduplica è molto frequente/costosa, ordinare per le
              colonne del PARTITION BY riduce sort/hash in tempdb.
    - Costo: indice largo (impatto in scrittura e storage).
    - Consiglio: crearlo TEMPORANEAMENTE nel job (prima della dedup di "ieri")
                 e dropparlo subito dopo.
    - NOTA: lasciare commentato se non necessario in modo permanente.
============================================================================ */
-- IF NOT EXISTS (
--     SELECT 1
--     FROM sys.indexes
--     WHERE object_id = OBJECT_ID(N'dbo.AUDITS')
--       AND name = N'IX_AUDITS_dedup'
-- )
-- BEGIN
--     CREATE NONCLUSTERED INDEX IX_AUDITS_dedup
--     ON dbo.AUDITS (
--         action_id,
--         succeeded,
--         session_id,
--         server_principal_name,
--         database_name,
--         object_name,
--         [statement],
--         event_time
--     )
--     INCLUDE (ID)
--     WITH (
--         DATA_COMPRESSION = PAGE,
--         SORT_IN_TEMPDB = ON,
--         FILLFACTOR = 95         -- lascia spazio per ridurre page split
--     );
-- END
-- GO

-- ------------------------------------------------------------
-- dbo.AUDIT_BACKUP_LOG: registro dei backup giornalieri
-- ------------------------------------------------------------

IF OBJECT_ID(N'dbo.AUDIT_BACKUP_LOG', N'U') IS NULL
BEGIN

    CREATE TABLE dbo.AUDIT_BACKUP_LOG
    (
         id_backup               INT            IDENTITY(1,1) NOT NULL
        ,giorno                  DATE           NOT NULL
        ,inizio_utc              DATETIME2(7)   NOT NULL
        ,fine_utc                DATETIME2(7)   NOT NULL
        ,max_id                  BIGINT         NOT NULL
        ,righe_attese            BIGINT         NOT NULL
        ,righe_esportate         BIGINT         NULL
        ,righe_eliminate         BIGINT         NULL
        ,righe_rilette_eliminate BIGINT         NULL
        ,file_zip                NVARCHAR(260)  NULL
        ,codice_rar              INT            NULL
        ,stato                   VARCHAR(20)    NOT NULL
        ,nota                    NVARCHAR(4000) NULL
        ,data_inizio             DATETIME2(0)   NOT NULL
        ,data_fine               DATETIME2(0)   NULL
        ,eseguito_da             NVARCHAR(128)  NOT NULL

        ,CONSTRAINT PK_AUDIT_BACKUP_LOG
            PRIMARY KEY CLUSTERED (id_backup)

        ,CONSTRAINT CK_AUDIT_BACKUP_LOG_stato
            CHECK (stato IN ('IN_CORSO', 'ESPORTATO', 'COMPLETATO', 'FALLITO'))

        ,CONSTRAINT CK_AUDIT_BACKUP_LOG_intervallo
            CHECK (fine_utc > inizio_utc)
    )
    ;

    ALTER TABLE dbo.AUDIT_BACKUP_LOG
    ADD CONSTRAINT DF_AUDIT_BACKUP_LOG_data_inizio DEFAULT (SYSDATETIME()) FOR data_inizio
    ;

    ALTER TABLE dbo.AUDIT_BACKUP_LOG
    ADD CONSTRAINT DF_AUDIT_BACKUP_LOG_eseguito_da DEFAULT (ORIGINAL_LOGIN()) FOR eseguito_da
    ;

END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM sys.indexes
    WHERE (1=1)
    AND object_id = OBJECT_ID(N'dbo.AUDIT_BACKUP_LOG')
    AND name      = N'UX_AUDIT_BACKUP_LOG_giorno_completato'
)
BEGIN

    CREATE UNIQUE NONCLUSTERED INDEX UX_AUDIT_BACKUP_LOG_giorno_completato
    ON dbo.AUDIT_BACKUP_LOG (giorno)
    WHERE stato = 'COMPLETATO'
    ;

END;
GO
