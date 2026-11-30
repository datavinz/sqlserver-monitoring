-- ============================================================
-- Script       : 12_database_audit_spec_AuditDBSpec.sql
-- Modulo       : server-audit
-- Scopo        : Modello della Database Audit Specification AuditDBSpec, collegata
--                ad AuditPrincipale: registra gli accessi ai dati (SELECT,
--                INSERT, UPDATE, DELETE, EXECUTE) con SCHEMA_OBJECT_ACCESS_GROUP,
--                riusciti e falliti, da parte di qualunque utenza.
-- Database     : il database da tracciare (<NomeDatabase>).
-- Prerequisiti : Server Audit AuditPrincipale
--                (10_server_audit_AuditPrincipale.sql).
-- Effetti      : crea e attiva la specification nel database indicato. Non
--                controlla se esiste gia': in quel caso il CREATE termina con
--                l'errore di SQL Server.
-- Note         : si esegue una volta per ogni database da tracciare, sostituendo
--                <NomeDatabase>. In un database senza la specification gli accessi
--                ai dati non sono registrati; le modifiche a struttura e
--                sicurezza restano registrate da AuditServerSpec. La copertura si
--                controlla con diagnostics/10_copertura_AuditDBSpec.sql.
-- ============================================================

USE [<NomeDatabase>]; -- Da Settare per ogni Database
GO

CREATE DATABASE AUDIT SPECIFICATION AuditDBSpec
FOR SERVER AUDIT AuditPrincipale
    ADD (SCHEMA_OBJECT_ACCESS_GROUP)
WITH (STATE = ON)
;
GO
