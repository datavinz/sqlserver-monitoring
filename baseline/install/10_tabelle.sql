-- ============================================================
-- Script       : 10_tabelle.sql
-- Modulo       : baseline
-- Scopo        : Crea le tabelle di baseline del modulo: storage, attese, query,
--                error log, esecuzioni dei job, TempDB, avvii dell'istanza,
--                volumi.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : database dbSERVER_MONITOR (common/install).
-- Effetti      : crea ogni tabella solo se non esiste; una tabella esistente
--                non viene modificata. JOB_LOG nasce con una riga iniziale
--                'ghost', usata come base del progressivo id_importazione.
-- ============================================================

USE dbSERVER_MONITOR;
GO

-- ------------------------------------------------------------
-- dbo.PESO_DB: Peso giornaliero di ogni database, file dati e log separati
-- ------------------------------------------------------------

IF OBJECT_ID(N'dbo.PESO_DB', N'U') IS NULL
BEGIN

    CREATE TABLE PESO_DB
    	(
    		ID INT IDENTITY(1,1) NOT NULL,
    		nome VARCHAR(max) NULL,
    		tipo_file VARCHAR(20) NULL,
    		GB FLOAT NULL,
    		DT DATE NULL,
    		GB_PRECEDENTE FLOAT NULL
    	) ON [PRIMARY] TEXTIMAGE_ON [PRIMARY]
    WITH ( DATA_COMPRESSION = ROW )

END;
GO

-- ------------------------------------------------------------
-- dbo.PESO_TAB_DB: Peso e righe giornalieri di ogni tabella di ogni database
-- ------------------------------------------------------------

IF OBJECT_ID(N'dbo.PESO_TAB_DB', N'U') IS NULL
BEGIN

    CREATE TABLE [dbo].[PESO_TAB_DB](
    	[ID] [int] IDENTITY(1,1) NOT NULL,
    	[DB] [nvarchar](128) NULL,
    	[TAB] [nvarchar](128) NULL,
    	[DT] [date] NULL,
    	[GB] [decimal](10, 2) NULL,
    	[RIGHE] [bigint] NULL,
    PRIMARY KEY CLUSTERED 
    (
    	[ID] ASC
    )WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF, DATA_COMPRESSION = ROW) ON [PRIMARY]
    ) ON [PRIMARY]

END;
GO

-- ------------------------------------------------------------
-- dbo.WAITSTATS: Fotografia giornaliera delle attese rilevanti
-- ------------------------------------------------------------

IF OBJECT_ID(N'dbo.WAITSTATS', N'U') IS NULL
BEGIN

    CREATE TABLE dbo.WAITSTATS 
    	(
           DT                 DATE NOT NULL		-- DT: la data in cui salvi lo snapshot
          ,WAIT_TYPE          NVARCHAR(100)		-- WAIT_TYPE: il tipo di attesa (es: PAGEIOLATCH_SH, CXPACKET, ecc.)
          ,WAIT_TIME_TOT      BIGINT			-- WAIT_TIME_TOT: tempo totale passato in attesa, in millisecondi
          ,ESECUZIONI_WAIT    BIGINT			-- ESECUZIONI_WAIT: quante volte quel tipo di attesa è avvenuto
          ,WAIT_TIME_AVG      DECIMAL(18,2)		-- WAIT_TIME_AVG: quanto è durata in media ogni attesa di quel tipo 
        )

END;
GO

-- ------------------------------------------------------------
-- dbo.QUERYSTATS: Le 10 query piu' costose per CPU di ogni giorno
-- ------------------------------------------------------------

IF OBJECT_ID(N'dbo.QUERYSTATS', N'U') IS NULL
BEGIN

    CREATE TABLE dbo.QUERYSTATS 
    	(
    		DT                DATE           NOT NULL
    		,QUERY_HASH        BINARY(8)      NOT NULL
    		,SQL_TEXT          NVARCHAR(4000) NULL
    		,CPU_MS_TOTALI     BIGINT         NOT NULL
    		,LETTURE_LOGICHE   BIGINT         NOT NULL
    		,ESECUZIONI        INT            NOT NULL
    		,CPU_MEDIO_MS      DECIMAL(18,2)  NOT NULL
    		,LETTURE_MEDIE     DECIMAL(18,2)  NOT NULL
    	)

END;
GO

-- ------------------------------------------------------------
-- dbo.ERROR_SQLS: Errori rilevanti dell'error log di SQL Server
-- ------------------------------------------------------------

IF OBJECT_ID(N'dbo.ERROR_SQLS', N'U') IS NULL
BEGIN

    CREATE TABLE dbo.ERROR_SQLS 
    		(
    			 DT_INSERIMENTO     DATETIME       NULL
    			,LOG_DATE           DATETIME       NULL
    			,PROCESS_INFO       NVARCHAR(100)  NULL
    			,MESSAGGIO          NVARCHAR(MAX)  NULL
    		)

END;
GO

-- ------------------------------------------------------------
-- dbo.JOB_LOG: Esecuzioni dei job di SQL Server Agent delle due istanze
-- ------------------------------------------------------------

IF OBJECT_ID(N'dbo.JOB_LOG', N'U') IS NULL
BEGIN

    CREATE TABLE [dbo].[JOB_LOG]
    			(
    				 [id]		[INT] IDENTITY PRIMARY KEY
    				,[nome_job] [NVARCHAR](128) NULL
    				,[istanza]	[VARCHAR](14) NULL
    				,[giorno]	[INT] NULL
    				,[orario_inizio]	[TIME](7) NULL
    				,[durata]			[TIME](7) NULL
    				,[data_modifica]	[DATE] NULL
    				,[ripetitivo]		[BIT]
    				,id_importazione	[INT]
    			) 

    	-- ----------------------------------------------------------------------------------------------
    	-- Riga fantasma per successivi inserimenti
    	INSERT INTO [dbo].[JOB_LOG] VALUES ('ghost',NULL,'20250529',NULL,NULL,NULL,0,0)

END;
GO

-- ------------------------------------------------------------
-- dbo.TEMPDB_LOG: Contatori di scrittura cumulativi dei file di TempDB
-- ------------------------------------------------------------

IF OBJECT_ID(N'dbo.TEMPDB_LOG', N'U') IS NULL
BEGIN

    CREATE TABLE [dbo].[TEMPDB_LOG](
    	[file_tempdb_name] [sysname] NOT NULL,
    	[num_of_writes] [bigint] NOT NULL,
    	[io_stall_write_ms] [bigint] NOT NULL,
    	[avg_write_ms] [numeric](38, 17) NULL,
    	[dt] [datetime] NOT NULL
    ) ON [PRIMARY]

END;
GO

-- ------------------------------------------------------------
-- dbo.MSSQL_START_TIME: Avvii dell'istanza
-- ------------------------------------------------------------

IF OBJECT_ID(N'dbo.MSSQL_START_TIME', N'U') IS NULL
BEGIN

    CREATE TABLE MSSQL_START_TIME
    	(
    		sqlserver_start_time DATETIME NOT NULL
    	) ON [PRIMARY];

END;
GO

-- ------------------------------------------------------------
-- dbo.DISK_USAGE_LOG: Storico dell'occupazione dei volumi
-- ------------------------------------------------------------

IF OBJECT_ID(N'dbo.DISK_USAGE_LOG', N'U') IS NULL
BEGIN

    CREATE TABLE [dbo].[DISK_USAGE_LOG](
    	[snapshot_time] [datetime2](0) NOT NULL,
    	[volume] [varchar](10) NOT NULL,
    	[free_gb] [decimal](18, 2) NOT NULL,
    	[used_gb] [decimal](18, 2) NOT NULL,
    	[totale_gb] [decimal](18, 2) NOT NULL,
    	[percent_used] [smallint] NOT NULL,
    	[utilizzo] [varchar](50) NULL
    ) ON [PRIMARY]

    CREATE NONCLUSTERED INDEX [IX_DISK_USAGE_LOG_time] ON [dbo].[DISK_USAGE_LOG]
    (
    	[snapshot_time] ASC
    )
    INCLUDE([volume],[used_gb],[totale_gb]) WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]

    ALTER TABLE [dbo].[DISK_USAGE_LOG] ADD  DEFAULT (sysdatetime()) FOR [snapshot_time]

END;
GO
