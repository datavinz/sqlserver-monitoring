-- ============================================================
-- Script       : 10_copertura_AuditDBSpec.sql
-- Modulo       : server-audit
-- Scopo        : Per ogni database utente online, dice se ha la Database Audit
--                Specification AuditDBSpec (colonna ha_dbspec, SI o NO).
-- Database     : qualsiasi: legge sys.databases e le specification di ogni
--                database con SQL dinamico.
-- Prerequisiti : permessi di lettura su tutti i database.
-- Effetti      : nessuno: sola lettura.
-- Note         : database utente = database_id > 4 (esclusi master, tempdb, model
--                e msdb). Controlla solo che la specification esista: una
--                specification disattivata risulta SI.
-- ============================================================

DECLARE @sql NVARCHAR(MAX) = N'';

SELECT @sql = @sql +
    N'UNION ALL ' +
    N'SELECT ' +
    N'     database_name = ' + QUOTENAME(d.name, '''') +
    N'    ,ha_dbspec     = CASE WHEN EXISTS ' +
    N'        (SELECT 1 FROM ' + QUOTENAME(d.name) + N'.sys.database_audit_specifications ' +
    N'         WHERE name = N''AuditDBSpec'') ' +
    N'        THEN ''SI'' ELSE ''NO'' END '
FROM sys.databases AS d
WHERE (1=1)
AND   d.database_id > 4
AND   d.state_desc  = N'ONLINE'
ORDER BY d.name
;

SET @sql = STUFF(@sql, 1, 10, N'');  -- rimuove il primo 'UNION ALL '

EXEC sp_executesql @sql;
