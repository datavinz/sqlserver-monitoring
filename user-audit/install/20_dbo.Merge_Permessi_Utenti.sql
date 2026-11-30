-- ============================================================
-- Script       : 20_dbo.Merge_Permessi_Utenti.sql
-- Modulo       : user-audit
-- Scopo        : Crea la procedura dbo.Merge_Permessi_Utenti: raccoglie login,
--                ruoli, mapping sui database e permessi espliciti dell'istanza
--                principale e dell'istanza secondaria (Linked Server) e li
--                storicizza in dbo.AUDIT_UTENTI con logica SCD2.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.AUDIT_UTENTI (10_tabelle.sql); Linked Server verso
--                l'istanza secondaria, chiamato con il suo indirizzo IP.
-- Effetti      : crea o modifica la procedura. All'esecuzione: chiude i
--                record correnti cambiati o scomparsi e inserisce le nuove
--                versioni, in un'unica transazione.
-- Note         : eseguita ogni giorno dal job AUDIT_UTENTI_MERGE. Un database
--                che non si riesce a leggere (stato diverso da ONLINE o errore
--                nella lettura) resta con l'ultima versione registrata: per
--                lui non si chiude e non si inserisce nulla. I record di un
--                database eliminato invece si chiudono.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.Merge_Permessi_Utenti
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @dt_esecuzione DATETIME = GETDATE();

    IF OBJECT_ID('tempdb..#staging') IS NOT NULL
        DROP TABLE #staging;

    CREATE TABLE #staging
    (
         source_instance    NVARCHAR(128)  NOT NULL
        ,server_login       NVARCHAR(128)  NOT NULL
        ,login_type         NVARCHAR(60)   NOT NULL
        ,is_disabled        BIT            NOT NULL
        ,default_database   NVARCHAR(128)  NOT NULL
        ,create_date_login  DATETIME       NOT NULL
        ,modify_date_login  DATETIME       NOT NULL
        ,server_role        NVARCHAR(128)  NOT NULL
        ,server_permission  NVARCHAR(MAX)  NOT NULL
        ,database_name      NVARCHAR(128)  NOT NULL
        ,db_user            NVARCHAR(128)  NOT NULL
        ,db_user_type       NVARCHAR(60)   NOT NULL
        ,default_schema     NVARCHAR(128)  NOT NULL
        ,db_role            NVARCHAR(128)  NOT NULL
        ,db_permission      NVARCHAR(MAX)  NOT NULL
        ,object_permission  NVARCHAR(MAX)  NOT NULL
    );

    -- Database esistenti ma non letti (non ONLINE o in errore): esclusi da
    -- chiusura e inserimento SCD2, cosi' restano con l'ultima versione nota
    IF OBJECT_ID('tempdb..#db_non_letti') IS NOT NULL
        DROP TABLE #db_non_letti;

    CREATE TABLE #db_non_letti
    (
         source_instance  NVARCHAR(128)  NOT NULL
        ,database_name    NVARCHAR(128)  NOT NULL
    );

    -- ========================================================
    -- SEZIONE ISTANZA PRINCIPALE
    -- ========================================================

    IF OBJECT_ID('tempdb..#login_princ') IS NOT NULL
        DROP TABLE #login_princ;

    SELECT
         server_login      = SP.name
        ,login_type        = SP.type_desc
        ,is_disabled       = SP.is_disabled
        ,default_database  = ISNULL(SP.default_database_name, 'N/A')
        ,create_date_login = SP.create_date
        ,modify_date_login = SP.modify_date
    INTO #login_princ
    FROM sys.server_principals AS SP
    WHERE SP.type IN ('S', 'U', 'G');

    IF OBJECT_ID('tempdb..#server_perm_princ') IS NOT NULL
        DROP TABLE #server_perm_princ;

    WITH
    A AS
    (
        SELECT
             server_login = SP.name
            ,permesso     = PERM.state_desc COLLATE DATABASE_DEFAULT + ':' + PERM.permission_name COLLATE DATABASE_DEFAULT
        FROM sys.server_permissions AS PERM
        INNER JOIN sys.server_principals AS SP ON SP.principal_id = PERM.grantee_principal_id
        WHERE SP.type IN ('S', 'U', 'G')
    )
    SELECT
         server_login      = server_login
        ,server_permission = STRING_AGG(permesso, ', ') WITHIN GROUP (ORDER BY permesso)
    INTO #server_perm_princ
    FROM A
    GROUP BY server_login;

    IF OBJECT_ID('tempdb..#db_mapping_princ') IS NOT NULL
        DROP TABLE #db_mapping_princ;

    CREATE TABLE #db_mapping_princ
    (
         database_name   NVARCHAR(128)  NOT NULL
        ,db_user         NVARCHAR(128)  NOT NULL
        ,db_user_type    NVARCHAR(60)   NOT NULL
        ,default_schema  NVARCHAR(128)  NOT NULL
        ,db_role         NVARCHAR(128)  NOT NULL
        ,server_login    NVARCHAR(128)  NOT NULL
    );

    DECLARE
         @db_name  NVARCHAR(128)
        ,@sql      NVARCHAR(MAX);

    INSERT INTO #db_non_letti (source_instance, database_name)
    SELECT '{{ISTANZA_PRINCIPALE}}', name
    FROM sys.databases
    WHERE (1=1)
    AND state <> 0
    AND name NOT IN ('tempdb');

    DECLARE cur_db CURSOR LOCAL FAST_FORWARD FOR
        SELECT name
        FROM sys.databases
        WHERE (1=1)
        AND state = 0
        AND name NOT IN ('tempdb');

    OPEN cur_db;
    FETCH NEXT FROM cur_db INTO @db_name;

    WHILE @@FETCH_STATUS = 0
    BEGIN

        SET @sql =
            N'USE ' + QUOTENAME(@db_name) + N';
            INSERT INTO #db_mapping_princ
            (database_name, db_user, db_user_type, default_schema, db_role, server_login)
            SELECT
                 DB_NAME()
                ,DP.name
                ,DP.type_desc
                ,ISNULL(DP.default_schema_name, ''N/A'')
                ,ISNULL(DR.name, ''N/A'')
                ,ISNULL(SP.name, ''N/A'')
            FROM sys.database_principals AS DP
            LEFT JOIN sys.database_role_members AS DRM
                ON DRM.member_principal_id = DP.principal_id
            LEFT JOIN sys.database_principals AS DR
                ON DR.principal_id = DRM.role_principal_id
                AND DR.type = ''R''
            LEFT JOIN sys.server_principals AS SP
                ON SP.sid = DP.sid
            WHERE DP.type IN (''S'', ''U'', ''G'')
            AND DP.name NOT IN (''dbo'', ''guest'', ''INFORMATION_SCHEMA'', ''sys'');';

        BEGIN TRY
            EXEC sp_executesql @sql;
        END TRY
        BEGIN CATCH
            PRINT 'Errore su database principale: ' + @db_name + ' - ' + ERROR_MESSAGE();
            INSERT INTO #db_non_letti (source_instance, database_name) VALUES ('{{ISTANZA_PRINCIPALE}}', @db_name);
        END CATCH;

        FETCH NEXT FROM cur_db INTO @db_name;

    END;

    CLOSE cur_db;
    DEALLOCATE cur_db;

    IF OBJECT_ID('tempdb..#db_perm_princ') IS NOT NULL
        DROP TABLE #db_perm_princ;

    CREATE TABLE #db_perm_princ
    (
         database_name     NVARCHAR(128)  NOT NULL
        ,server_login      NVARCHAR(128)  NOT NULL
        ,db_user           NVARCHAR(128)  NOT NULL
        ,db_permission     NVARCHAR(MAX)  NOT NULL
        ,object_permission NVARCHAR(MAX)  NOT NULL
    );

    DECLARE cur_perm_princ CURSOR LOCAL FAST_FORWARD FOR
        SELECT name
        FROM sys.databases
        WHERE (1=1)
        AND state = 0
        AND name NOT IN ('tempdb');

    OPEN cur_perm_princ;
    FETCH NEXT FROM cur_perm_princ INTO @db_name;

    WHILE @@FETCH_STATUS = 0
    BEGIN

        SET @sql =
            N'USE ' + QUOTENAME(@db_name) + N';
            WITH PERM_RAW AS
            (
                SELECT
                     DB_NAME() AS database_name
                    ,DP.name AS db_user
                    ,ISNULL(SP.name, ''N/A'') AS server_login
                    ,PERM.class
                    ,CASE PERM.class
                        WHEN 0 THEN PERM.state_desc COLLATE DATABASE_DEFAULT + '':'' + PERM.permission_name COLLATE DATABASE_DEFAULT
                        WHEN 1 THEN PERM.state_desc COLLATE DATABASE_DEFAULT + '':'' + PERM.permission_name COLLATE DATABASE_DEFAULT + '':'' + SCHEMA_NAME(O.schema_id) + ''.'' + O.name
                        WHEN 3 THEN PERM.state_desc COLLATE DATABASE_DEFAULT + '':'' + PERM.permission_name COLLATE DATABASE_DEFAULT + '':SCHEMA:'' + S.name
                     END AS descrittore
                FROM sys.database_permissions AS PERM
                INNER JOIN sys.database_principals AS DP ON DP.principal_id = PERM.grantee_principal_id
                LEFT JOIN sys.server_principals AS SP    ON SP.sid = DP.sid
                LEFT JOIN sys.objects AS O               ON PERM.class = 1 AND O.object_id = PERM.major_id
                LEFT JOIN sys.schemas AS S               ON PERM.class = 3 AND S.schema_id = PERM.major_id
                WHERE DP.type IN (''S'', ''U'', ''G'')
                AND DP.name NOT IN (''dbo'', ''guest'', ''INFORMATION_SCHEMA'', ''sys'')
                AND PERM.class IN (0, 1, 3)
                AND (PERM.class != 1 OR PERM.minor_id = 0)
            )
            INSERT INTO #db_perm_princ
            (database_name, server_login, db_user, db_permission, object_permission)
            SELECT
                 database_name
                ,server_login
                ,db_user
                ,ISNULL(STRING_AGG(CASE WHEN class = 0      THEN descrittore END, '', '') WITHIN GROUP (ORDER BY descrittore), ''N/A'')
                ,ISNULL(STRING_AGG(CASE WHEN class IN (1,3) THEN descrittore END, '', '') WITHIN GROUP (ORDER BY descrittore), ''N/A'')
            FROM PERM_RAW
            GROUP BY database_name, server_login, db_user;';

        BEGIN TRY
            EXEC sp_executesql @sql;
        END TRY
        BEGIN CATCH
            PRINT 'Errore permessi su database principale: ' + @db_name + ' - ' + ERROR_MESSAGE();
            INSERT INTO #db_non_letti (source_instance, database_name) VALUES ('{{ISTANZA_PRINCIPALE}}', @db_name);
        END CATCH;

        FETCH NEXT FROM cur_perm_princ INTO @db_name;

    END;

    CLOSE cur_perm_princ;
    DEALLOCATE cur_perm_princ;

    WITH
    A AS
    (
        SELECT
             server_login      = LC.server_login
            ,login_type        = LC.login_type
            ,is_disabled       = LC.is_disabled
            ,default_database  = LC.default_database
            ,create_date_login = LC.create_date_login
            ,modify_date_login = LC.modify_date_login
            ,server_role       = ISNULL(SR.name, 'N/A')
            ,server_permission = ISNULL(SPC.server_permission, 'N/A')
            ,database_name     = CAST('N/A' AS NVARCHAR(128))
            ,db_user           = CAST('N/A' AS NVARCHAR(128))
            ,db_user_type      = CAST('N/A' AS NVARCHAR(60))
            ,default_schema    = CAST('N/A' AS NVARCHAR(128))
            ,db_role           = CAST('N/A' AS NVARCHAR(128))
            ,db_permission     = CAST('N/A' AS NVARCHAR(MAX))
            ,object_permission = CAST('N/A' AS NVARCHAR(MAX))
        FROM #login_princ AS LC
        LEFT JOIN sys.server_role_members AS SRM
            ON SRM.member_principal_id = (SELECT principal_id FROM sys.server_principals WHERE name = LC.server_login)
        LEFT JOIN sys.server_principals AS SR
            ON SR.principal_id = SRM.role_principal_id AND SR.type = 'R'
        LEFT JOIN #server_perm_princ AS SPC
            ON SPC.server_login = LC.server_login
    )
    ,B AS
    (
        SELECT
             server_login      = LC.server_login
            ,login_type        = LC.login_type
            ,is_disabled       = LC.is_disabled
            ,default_database  = LC.default_database
            ,create_date_login = LC.create_date_login
            ,modify_date_login = LC.modify_date_login
            ,server_role       = CAST('N/A' AS NVARCHAR(128))
            ,server_permission = CAST('N/A' AS NVARCHAR(MAX))
            ,database_name     = DM.database_name
            ,db_user           = DM.db_user
            ,db_user_type      = DM.db_user_type
            ,default_schema    = DM.default_schema
            ,db_role           = DM.db_role
            ,db_permission     = ISNULL(DPC.db_permission, 'N/A')
            ,object_permission = ISNULL(DPC.object_permission, 'N/A')
        FROM #db_mapping_princ AS DM
        INNER JOIN #login_princ AS LC ON LC.server_login = DM.server_login
        LEFT JOIN #db_perm_princ AS DPC
            ON DPC.database_name = DM.database_name
            AND DPC.db_user      = DM.db_user
        WHERE DM.server_login != 'N/A'
    )
    INSERT INTO #staging
    (source_instance, server_login, login_type, is_disabled, default_database,
     create_date_login, modify_date_login, server_role, server_permission,
     database_name, db_user, db_user_type, default_schema, db_role,
     db_permission, object_permission)
    SELECT '{{ISTANZA_PRINCIPALE}}', server_login, login_type, is_disabled, default_database,
           create_date_login, modify_date_login, server_role, server_permission,
           database_name, db_user, db_user_type, default_schema, db_role,
           db_permission, object_permission
    FROM A
    UNION ALL
    SELECT '{{ISTANZA_PRINCIPALE}}', server_login, login_type, is_disabled, default_database,
           create_date_login, modify_date_login, server_role, server_permission,
           database_name, db_user, db_user_type, default_schema, db_role,
           db_permission, object_permission
    FROM B;

    -- ========================================================
    -- SEZIONE ISTANZA SECONDARIA (Linked Server)
    -- ========================================================

    IF OBJECT_ID('tempdb..#login_sec') IS NOT NULL
        DROP TABLE #login_sec;

    SELECT
         server_login      = SP.name
        ,login_type        = SP.type_desc
        ,is_disabled       = SP.is_disabled
        ,default_database  = ISNULL(SP.default_database_name, 'N/A')
        ,create_date_login = SP.create_date
        ,modify_date_login = SP.modify_date
    INTO #login_sec
    FROM [{{IP_SECONDARIA}}].master.sys.server_principals AS SP
    WHERE SP.type IN ('S', 'U', 'G');

    IF OBJECT_ID('tempdb..#server_perm_sec') IS NOT NULL
        DROP TABLE #server_perm_sec;

    WITH
    A AS
    (
        SELECT
             server_login = SP.name
            ,permesso     = PERM.state_desc COLLATE DATABASE_DEFAULT + ':' + PERM.permission_name COLLATE DATABASE_DEFAULT
        FROM [{{IP_SECONDARIA}}].master.sys.server_permissions AS PERM
        INNER JOIN [{{IP_SECONDARIA}}].master.sys.server_principals AS SP
            ON SP.principal_id = PERM.grantee_principal_id
        WHERE SP.type IN ('S', 'U', 'G')
    )
    SELECT
         server_login      = server_login
        ,server_permission = STRING_AGG(permesso, ', ') WITHIN GROUP (ORDER BY permesso)
    INTO #server_perm_sec
    FROM A
    GROUP BY server_login;

    IF OBJECT_ID('tempdb..#db_mapping_sec') IS NOT NULL
        DROP TABLE #db_mapping_sec;

    CREATE TABLE #db_mapping_sec
    (
         database_name   NVARCHAR(128)  NOT NULL
        ,db_user         NVARCHAR(128)  NOT NULL
        ,db_user_type    NVARCHAR(60)   NOT NULL
        ,default_schema  NVARCHAR(128)  NOT NULL
        ,db_role         NVARCHAR(128)  NOT NULL
        ,server_login    NVARCHAR(128)  NOT NULL
    );

    IF OBJECT_ID('tempdb..#db_list_sec') IS NOT NULL
        DROP TABLE #db_list_sec;

    SELECT name
    INTO #db_list_sec
    FROM [{{IP_SECONDARIA}}].master.sys.databases
    WHERE (1=1)
    AND state = 0
    AND name NOT IN ('tempdb');

    INSERT INTO #db_non_letti (source_instance, database_name)
    SELECT '{{ISTANZA_SECONDARIA}}', name
    FROM [{{IP_SECONDARIA}}].master.sys.databases
    WHERE (1=1)
    AND state <> 0
    AND name NOT IN ('tempdb');

    DECLARE
         @db_name_sec  NVARCHAR(128)
        ,@sql_sec      NVARCHAR(MAX)
        ,@openquery   NVARCHAR(MAX);

    DECLARE cur_db_sec CURSOR LOCAL FAST_FORWARD FOR
        SELECT name FROM #db_list_sec;

    OPEN cur_db_sec;
    FETCH NEXT FROM cur_db_sec INTO @db_name_sec;

    WHILE @@FETCH_STATUS = 0
    BEGIN

        SET @openquery =
            N'SELECT
                 database_name  = ' + QUOTENAME(@db_name_sec, '''') + N',
                 db_user        = DP.name,
                 db_user_type   = DP.type_desc,
                 default_schema = ISNULL(DP.default_schema_name, ''N/A''),
                 db_role        = ISNULL(DR.name, ''N/A''),
                 server_login   = ISNULL(SP.name, ''N/A'')
              FROM ' + QUOTENAME(@db_name_sec) + N'.sys.database_principals AS DP
              LEFT JOIN ' + QUOTENAME(@db_name_sec) + N'.sys.database_role_members AS DRM
                  ON DRM.member_principal_id = DP.principal_id
              LEFT JOIN ' + QUOTENAME(@db_name_sec) + N'.sys.database_principals AS DR
                  ON DR.principal_id = DRM.role_principal_id
                  AND DR.type = ''R''
              LEFT JOIN sys.server_principals AS SP
                  ON SP.sid = DP.sid
              WHERE DP.type IN (''S'', ''U'', ''G'')
              AND DP.name NOT IN (''dbo'', ''guest'', ''INFORMATION_SCHEMA'', ''sys'')';

        SET @sql_sec =
            N'INSERT INTO #db_mapping_sec
              (database_name, db_user, db_user_type, default_schema, db_role, server_login)
              SELECT database_name, db_user, db_user_type, default_schema, db_role, server_login
              FROM OPENQUERY([{{IP_SECONDARIA}}], ''' + REPLACE(@openquery, '''', '''''') + N''')';

        BEGIN TRY
            EXEC sp_executesql @sql_sec;
        END TRY
        BEGIN CATCH
            PRINT 'Errore su database remoto: ' + @db_name_sec + ' - ' + ERROR_MESSAGE();
            INSERT INTO #db_non_letti (source_instance, database_name) VALUES ('{{ISTANZA_SECONDARIA}}', @db_name_sec);
        END CATCH;

        FETCH NEXT FROM cur_db_sec INTO @db_name_sec;

    END;

    CLOSE cur_db_sec;
    DEALLOCATE cur_db_sec;

    IF OBJECT_ID('tempdb..#db_perm_sec') IS NOT NULL
        DROP TABLE #db_perm_sec;

    CREATE TABLE #db_perm_sec
    (
         database_name     NVARCHAR(128)  NOT NULL
        ,server_login      NVARCHAR(128)  NOT NULL
        ,db_user           NVARCHAR(128)  NOT NULL
        ,db_permission     NVARCHAR(MAX)  NOT NULL
        ,object_permission NVARCHAR(MAX)  NOT NULL
    );

    DECLARE cur_perm_sec CURSOR LOCAL FAST_FORWARD FOR
        SELECT name FROM #db_list_sec;

    OPEN cur_perm_sec;
    FETCH NEXT FROM cur_perm_sec INTO @db_name_sec;

    WHILE @@FETCH_STATUS = 0
    BEGIN

        SET @openquery =
            N'WITH PERM_RAW AS (
                SELECT
                     database_name = ' + QUOTENAME(@db_name_sec, '''') + N'
                    ,db_user       = DP.name
                    ,server_login  = ISNULL(SP.name, ''N/A'')
                    ,class         = PERM.class
                    ,descrittore   =
                      CASE PERM.class
                          WHEN 0 THEN PERM.state_desc COLLATE DATABASE_DEFAULT + '':'' + PERM.permission_name COLLATE DATABASE_DEFAULT
                          WHEN 1 THEN PERM.state_desc COLLATE DATABASE_DEFAULT + '':'' + PERM.permission_name COLLATE DATABASE_DEFAULT + '':'' + SCHEMA_NAME(O.schema_id) + ''.'' + O.name
                          WHEN 3 THEN PERM.state_desc COLLATE DATABASE_DEFAULT + '':'' + PERM.permission_name COLLATE DATABASE_DEFAULT + '':SCHEMA:'' + S.name
                      END
                FROM ' + QUOTENAME(@db_name_sec) + N'.sys.database_permissions AS PERM
                INNER JOIN ' + QUOTENAME(@db_name_sec) + N'.sys.database_principals AS DP ON DP.principal_id = PERM.grantee_principal_id
                LEFT JOIN sys.server_principals AS SP                             ON SP.sid = DP.sid
                LEFT JOIN ' + QUOTENAME(@db_name_sec) + N'.sys.objects AS O                 ON PERM.class = 1 AND O.object_id = PERM.major_id
                LEFT JOIN ' + QUOTENAME(@db_name_sec) + N'.sys.schemas AS S                 ON PERM.class = 3 AND S.schema_id = PERM.major_id
                WHERE DP.type IN (''S'', ''U'', ''G'')
                AND DP.name NOT IN (''dbo'', ''guest'', ''INFORMATION_SCHEMA'', ''sys'')
                AND PERM.class IN (0, 1, 3)
                AND (PERM.class != 1 OR PERM.minor_id = 0)
              )
              SELECT
                 database_name     = database_name,
                 server_login      = server_login,
                 db_user           = db_user,
                 db_permission     = ISNULL(STRING_AGG(CASE WHEN class = 0      THEN descrittore END, '', '') WITHIN GROUP (ORDER BY descrittore), ''N/A''),
                 object_permission = ISNULL(STRING_AGG(CASE WHEN class IN (1,3) THEN descrittore END, '', '') WITHIN GROUP (ORDER BY descrittore), ''N/A'')
              FROM PERM_RAW
              GROUP BY database_name, server_login, db_user';

        SET @sql_sec =
            N'INSERT INTO #db_perm_sec
              (database_name, server_login, db_user, db_permission, object_permission)
              SELECT database_name, server_login, db_user, db_permission, object_permission
              FROM OPENQUERY([{{IP_SECONDARIA}}], ''' + REPLACE(@openquery, '''', '''''') + N''')';

        BEGIN TRY
            EXEC sp_executesql @sql_sec;
        END TRY
        BEGIN CATCH
            PRINT 'Errore permessi su database remoto: ' + @db_name_sec + ' - ' + ERROR_MESSAGE();
            INSERT INTO #db_non_letti (source_instance, database_name) VALUES ('{{ISTANZA_SECONDARIA}}', @db_name_sec);
        END CATCH;

        FETCH NEXT FROM cur_perm_sec INTO @db_name_sec;

    END;

    CLOSE cur_perm_sec;
    DEALLOCATE cur_perm_sec;

    WITH
    A AS
    (
        SELECT
             server_login      = LX.server_login
            ,login_type        = LX.login_type
            ,is_disabled       = LX.is_disabled
            ,default_database  = LX.default_database
            ,create_date_login = LX.create_date_login
            ,modify_date_login = LX.modify_date_login
            ,server_role       = ISNULL(SR.name, 'N/A')
            ,server_permission = ISNULL(SPX.server_permission, 'N/A')
            ,database_name     = CAST('N/A' AS NVARCHAR(128))
            ,db_user           = CAST('N/A' AS NVARCHAR(128))
            ,db_user_type      = CAST('N/A' AS NVARCHAR(60))
            ,default_schema    = CAST('N/A' AS NVARCHAR(128))
            ,db_role           = CAST('N/A' AS NVARCHAR(128))
            ,db_permission     = CAST('N/A' AS NVARCHAR(MAX))
            ,object_permission = CAST('N/A' AS NVARCHAR(MAX))
        FROM #login_sec AS LX
        LEFT JOIN [{{IP_SECONDARIA}}].master.sys.server_role_members AS SRM
            ON SRM.member_principal_id = (
                SELECT principal_id
                FROM [{{IP_SECONDARIA}}].master.sys.server_principals
                WHERE name = LX.server_login
            )
        LEFT JOIN [{{IP_SECONDARIA}}].master.sys.server_principals AS SR
            ON SR.principal_id = SRM.role_principal_id AND SR.type = 'R'
        LEFT JOIN #server_perm_sec AS SPX
            ON SPX.server_login = LX.server_login
    )
    ,B AS
    (
        SELECT
             server_login      = LX.server_login
            ,login_type        = LX.login_type
            ,is_disabled       = LX.is_disabled
            ,default_database  = LX.default_database
            ,create_date_login = LX.create_date_login
            ,modify_date_login = LX.modify_date_login
            ,server_role       = CAST('N/A' AS NVARCHAR(128))
            ,server_permission = CAST('N/A' AS NVARCHAR(MAX))
            ,database_name     = DM.database_name
            ,db_user           = DM.db_user
            ,db_user_type      = DM.db_user_type
            ,default_schema    = DM.default_schema
            ,db_role           = DM.db_role
            ,db_permission     = ISNULL(DPX.db_permission, 'N/A')
            ,object_permission = ISNULL(DPX.object_permission, 'N/A')
        FROM #db_mapping_sec AS DM
        INNER JOIN #login_sec AS LX ON LX.server_login = DM.server_login
        LEFT JOIN #db_perm_sec AS DPX
            ON DPX.database_name = DM.database_name
            AND DPX.db_user      = DM.db_user
        WHERE DM.server_login != 'N/A'
    )
    INSERT INTO #staging
    (source_instance, server_login, login_type, is_disabled, default_database,
     create_date_login, modify_date_login, server_role, server_permission,
     database_name, db_user, db_user_type, default_schema, db_role,
     db_permission, object_permission)
    SELECT '{{ISTANZA_SECONDARIA}}', server_login, login_type, is_disabled, default_database,
           create_date_login, modify_date_login, server_role, server_permission,
           database_name, db_user, db_user_type, default_schema, db_role,
           db_permission, object_permission
    FROM A
    UNION ALL
    SELECT '{{ISTANZA_SECONDARIA}}', server_login, login_type, is_disabled, default_database,
           create_date_login, modify_date_login, server_role, server_permission,
           database_name, db_user, db_user_type, default_schema, db_role,
           db_permission, object_permission
    FROM B;

    -- ========================================================
    -- STEP 2 E 3 IN UN'UNICA TRANSAZIONE: con XACT_ABORT un errore
    -- annulla chiusura e inserimento insieme e arriva al job
    -- ========================================================

    SET XACT_ABORT ON;

    BEGIN TRANSACTION;

    -- ========================================================
    -- STEP 2 - SCD2: CHIUSURA record modificati o scomparsi
    -- ========================================================

    UPDATE AU
    SET
         data_fine_validita  = @dt_esecuzione
        ,is_current          = 0
    FROM dbo.AUDIT_UTENTI AS AU
    WHERE AU.is_current = 1
    AND NOT EXISTS
    (
        SELECT 1
        FROM #staging AS S
        WHERE (1=1)
        AND S.source_instance    = AU.source_instance
        AND S.server_login       = AU.server_login
        AND S.server_role        = AU.server_role
        AND S.database_name      = AU.database_name
        AND S.db_role            = AU.db_role
        AND S.login_type         = AU.login_type
        AND S.is_disabled        = AU.is_disabled
        AND S.default_database   = AU.default_database
        AND S.db_user            = AU.db_user
        AND S.db_user_type       = AU.db_user_type
        AND S.default_schema     = AU.default_schema
        AND S.server_permission  = AU.server_permission
        AND S.db_permission      = AU.db_permission
        AND S.object_permission  = AU.object_permission
    )
    AND NOT EXISTS
    (
        SELECT 1
        FROM #db_non_letti AS NL
        WHERE (1=1)
        AND NL.source_instance = AU.source_instance
        AND NL.database_name   = AU.database_name
    );

    -- ========================================================
    -- STEP 3 - SCD2: INSERT nuovi record e nuove versioni
    -- ========================================================

    INSERT INTO dbo.AUDIT_UTENTI
    (source_instance, server_login, login_type, is_disabled, default_database,
     create_date_login, modify_date_login, server_role, server_permission,
     database_name, db_user, db_user_type, default_schema, db_role,
     db_permission, object_permission,
     data_inizio_validita, data_fine_validita, is_current, data_inserimento)
    SELECT
         S.source_instance, S.server_login, S.login_type, S.is_disabled, S.default_database
        ,S.create_date_login, S.modify_date_login, S.server_role, S.server_permission
        ,S.database_name, S.db_user, S.db_user_type, S.default_schema, S.db_role
        ,S.db_permission, S.object_permission
        ,@dt_esecuzione, NULL, CAST(1 AS BIT), @dt_esecuzione
    FROM #staging AS S
    WHERE NOT EXISTS
    (
        SELECT 1
        FROM dbo.AUDIT_UTENTI AS AU
        WHERE (1=1)
        AND AU.is_current        = 1
        AND AU.source_instance   = S.source_instance
        AND AU.server_login      = S.server_login
        AND AU.server_role       = S.server_role
        AND AU.database_name     = S.database_name
        AND AU.db_role           = S.db_role
        AND AU.login_type        = S.login_type
        AND AU.is_disabled       = S.is_disabled
        AND AU.default_database  = S.default_database
        AND AU.db_user           = S.db_user
        AND AU.db_user_type      = S.db_user_type
        AND AU.default_schema    = S.default_schema
        AND AU.server_permission = S.server_permission
        AND AU.db_permission     = S.db_permission
        AND AU.object_permission = S.object_permission
    )
    AND NOT EXISTS
    (
        SELECT 1
        FROM #db_non_letti AS NL
        WHERE (1=1)
        AND NL.source_instance = S.source_instance
        AND NL.database_name   = S.database_name
    );

    COMMIT TRANSACTION;

    -- ========================================================
    -- STEP 4 - Pulizia tabelle temporanee
    -- ========================================================

    DROP TABLE IF EXISTS #staging;
    DROP TABLE IF EXISTS #login_princ;
    DROP TABLE IF EXISTS #server_perm_princ;
    DROP TABLE IF EXISTS #db_mapping_princ;
    DROP TABLE IF EXISTS #db_perm_princ;
    DROP TABLE IF EXISTS #login_sec;
    DROP TABLE IF EXISTS #server_perm_sec;
    DROP TABLE IF EXISTS #db_mapping_sec;
    DROP TABLE IF EXISTS #db_perm_sec;
    DROP TABLE IF EXISTS #db_list_sec;
    DROP TABLE IF EXISTS #db_non_letti;

END;
GO
