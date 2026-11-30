-- ============================================================
-- Script       : 11_server_audit_spec_AuditServerSpec.sql
-- Modulo       : server-audit
-- Scopo        : Crea e attiva la Server Audit Specification AuditServerSpec,
--                collegata ad AuditPrincipale: registra le modifiche di istanza a
--                ruoli, permessi, oggetti, principal e proprietari, in tutti i
--                database, anche in quelli senza AuditDBSpec.
-- Database     : master
-- Prerequisiti : Server Audit AuditPrincipale
--                (10_server_audit_AuditPrincipale.sql).
-- Effetti      : crea e attiva la specification. Non controlla se esiste gia': in
--                quel caso il CREATE termina con l'errore di SQL Server.
-- Note         : 16 gruppi di azioni in cinque famiglie: appartenenza ai ruoli,
--                permessi, modifiche a database e oggetti, principal, cambi di
--                proprietario. Gli accessi ai dati li registra AuditDBSpec,
--                database per database. Login, logout, backup e restore dei
--                database non sono registrati.
-- ============================================================

USE master;
GO

CREATE SERVER AUDIT SPECIFICATION AuditServerSpec
FOR SERVER AUDIT AuditPrincipale
     ADD (DATABASE_ROLE_MEMBER_CHANGE_GROUP)
    ,ADD (SERVER_ROLE_MEMBER_CHANGE_GROUP)
    ,ADD (DATABASE_PERMISSION_CHANGE_GROUP)
    ,ADD (DATABASE_OBJECT_PERMISSION_CHANGE_GROUP)
    ,ADD (SCHEMA_OBJECT_PERMISSION_CHANGE_GROUP)
    ,ADD (SERVER_OBJECT_PERMISSION_CHANGE_GROUP)
    ,ADD (SERVER_PERMISSION_CHANGE_GROUP)
    ,ADD (DATABASE_CHANGE_GROUP)
    ,ADD (DATABASE_OBJECT_CHANGE_GROUP)
    ,ADD (DATABASE_PRINCIPAL_CHANGE_GROUP)
    ,ADD (SCHEMA_OBJECT_CHANGE_GROUP)
    ,ADD (SERVER_OBJECT_CHANGE_GROUP)
    ,ADD (SERVER_PRINCIPAL_CHANGE_GROUP)
    ,ADD (DATABASE_OBJECT_OWNERSHIP_CHANGE_GROUP)
    ,ADD (SCHEMA_OBJECT_OWNERSHIP_CHANGE_GROUP)
    ,ADD (SERVER_OBJECT_OWNERSHIP_CHANGE_GROUP)
WITH (STATE = ON)
;
GO
