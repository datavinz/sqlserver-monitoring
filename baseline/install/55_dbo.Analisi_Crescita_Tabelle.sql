-- ============================================================
-- Script       : 55_dbo.Analisi_Crescita_Tabelle.sql
-- Modulo       : baseline
-- Scopo        : Confronta peso e righe di ogni tabella di un database fra
--                l'ultima rilevazione e quella di @p_giorni giorni prima.
-- Database     : dbSERVER_MONITOR
-- Prerequisiti : dbo.PESO_TAB_DB alimentata da dbo.Insert_PESO_TAB_DB.
-- Effetti      : nessuno: sola lettura.
-- ============================================================

USE dbSERVER_MONITOR;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE [dbo].[Analisi_Crescita_Tabelle]
    @p_db      NVARCHAR(128)
   ,@p_giorni  INT = 30
AS
BEGIN
    SET NOCOUNT ON;

    -- -----------------------------------------------------------------------
    -- Variabili di lavoro
    -- -----------------------------------------------------------------------
    DECLARE @dt_ultima  DATE;
    DECLARE @dt_target  DATE;
    DECLARE @dt_base    DATE;

    -- Ultima rilevazione disponibile per il database richiesto
    SELECT @dt_ultima = MAX(DT)

    FROM dbo.PESO_TAB_DB
    WHERE DB = @p_db;

    IF @dt_ultima IS NULL
    BEGIN
        PRINT '[ATTENZIONE] Nessuna rilevazione trovata per il database: ' + @p_db;
        RETURN;
    END;

    -- Data target: ultima rilevazione meno i giorni richiesti
    SET @dt_target = DATEADD(DAY, -@p_giorni, @dt_ultima);

    -- Rilevazione piu vicina alla data target (uguale o precedente)
    SELECT @dt_base = MAX(DT)

    FROM dbo.PESO_TAB_DB
    WHERE (1=1)
    AND DB = @p_db
    AND DT <= @dt_target;

    -- Fallback: se nessuna rilevazione prima del target, usa la prima disponibile
    IF @dt_base IS NULL
    BEGIN
        SELECT @dt_base = MIN(DT)

        FROM dbo.PESO_TAB_DB
        WHERE DB = @p_db;

        PRINT '[INFO] Nessuna rilevazione prima del ' + CONVERT(NVARCHAR(10), @dt_target, 23)
            + '. Uso la prima disponibile: ' + CONVERT(NVARCHAR(10), @dt_base, 23);
    END;

    -- Se base e ultima coincidono, nessun confronto possibile
    IF @dt_base = @dt_ultima
    BEGIN
        PRINT '[ATTENZIONE] Rilevazione base e ultima coincidono ('
            + CONVERT(NVARCHAR(10), @dt_base, 23) + '). Nessun confronto possibile.';
        RETURN;
    END;

    -- Riepilogo parametri
    PRINT '[INFO] Database:            ' + @p_db;
    PRINT '[INFO] Rilevazione base:    ' + CONVERT(NVARCHAR(10), @dt_base, 23);
    PRINT '[INFO] Rilevazione ultima:  ' + CONVERT(NVARCHAR(10), @dt_ultima, 23);
    PRINT '[INFO] Giorni effettivi:    ' + CAST(DATEDIFF(DAY, @dt_base, @dt_ultima) AS NVARCHAR(10));

    -- -----------------------------------------------------------------------
    -- Confronto per tabella
    -- -----------------------------------------------------------------------
    WITH
    A AS
    ( -- RILEVAZIONE BASE

        SELECT

             tab   = TAB
            ,gb    = GB
            ,righe = RIGHE

        FROM dbo.PESO_TAB_DB
        WHERE (1=1)
        AND DB = @p_db
        AND DT = @dt_base

    )
    ,B AS
    ( -- RILEVAZIONE ULTIMA

        SELECT

             tab   = TAB
            ,gb    = GB
            ,righe = RIGHE

        FROM dbo.PESO_TAB_DB
        WHERE (1=1)
        AND DB = @p_db
        AND DT = @dt_ultima

    )

    SELECT

         tab          = COALESCE(B.tab, A.tab)
        ,dt_base      = @dt_base
        ,gb_base      = ISNULL(A.gb, 0)
        ,righe_base   = ISNULL(A.righe, 0)
        ,dt_ultima    = @dt_ultima
        ,gb_ultima    = ISNULL(B.gb, 0)
        ,righe_ultima = ISNULL(B.righe, 0)
        ,diff_gb      = ISNULL(B.gb, 0) - ISNULL(A.gb, 0)
        ,diff_righe   = ISNULL(B.righe, 0) - ISNULL(A.righe, 0)

    FROM B
    FULL OUTER JOIN A
    ON B.tab = A.tab
    WHERE ISNULL(B.gb, 0) - ISNULL(A.gb, 0) <> 0
    ORDER BY ISNULL(B.gb, 0) - ISNULL(A.gb, 0) DESC
    ;

END;
GO
