-- ============================================================
-- Script       : 10_database.sql
-- Modulo       : common
-- Scopo        : Crea il database dbSERVER_MONITOR, che contiene le tabelle
--                e le procedure di tutti i moduli del monitoraggio.
-- Database     : master
-- Prerequisiti : permessi per creare un database.
-- Effetti      : crea il database con le impostazioni predefinite
--                dell'istanza (file, collation, modello di recupero) se non
--                esiste; se esiste non modifica nulla.
-- Note         : da eseguire per primo, prima degli script dei moduli.
-- ============================================================

USE master;
GO

IF DB_ID(N'dbSERVER_MONITOR') IS NULL
BEGIN
    CREATE DATABASE dbSERVER_MONITOR;
END;
GO
