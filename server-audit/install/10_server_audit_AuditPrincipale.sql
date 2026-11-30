-- ============================================================
-- Script       : 10_server_audit_AuditPrincipale.sql
-- Modulo       : server-audit
-- Scopo        : Crea il Server Audit AuditPrincipale e lo attiva. Riceve gli
--                eventi da AuditServerSpec e da AuditDBSpec e li scrive in file
--                .sqlaudit nella cartella dell'audit.
-- Database     : master
-- Prerequisiti : cartella {{DRIVE_AUDIT}}\, scrivibile dall'account del
--                servizio SQL Server; permesso ALTER ANY SERVER AUDIT.
-- Effetti      : crea e attiva il Server Audit. Non controlla se esiste gia': in
--                quel caso il CREATE termina con l'errore di SQL Server.
-- Note         : file da 50 MB al massimo, fino a 10 file: raggiunto il decimo,
--                SQL Server elimina il piu' vecchio. QUEUE_DELAY 1000: gli eventi
--                si scrivono al piu' un secondo dopo l'operazione. ON_FAILURE
--                CONTINUE: se la scrittura fallisce l'istanza continua a lavorare
--                e gli eventi non scritti si perdono. Nessun AUDIT_GUID: SQL
--                Server genera il GUID alla creazione. I file sono letti e
--                cancellati ogni 10 minuti dal job AUDIT_TRASFERIMENTO.
-- ============================================================

USE master;
GO

/****** Object: Audit [AuditPrincipale] ******/
CREATE SERVER AUDIT AuditPrincipale
TO FILE
(
     FILEPATH           = N'{{DRIVE_AUDIT}}\'
    ,MAXSIZE            = 50 MB
    ,MAX_ROLLOVER_FILES = 10
    ,RESERVE_DISK_SPACE = OFF
)
WITH
(
     QUEUE_DELAY = 1000
    ,ON_FAILURE  = CONTINUE
)
;
GO

ALTER SERVER AUDIT AuditPrincipale WITH (STATE = ON);
GO
