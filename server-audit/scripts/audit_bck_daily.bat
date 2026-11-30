@echo off
:: ============================================================
:: Script       : audit_bck_daily.bat
:: Modulo       : server-audit
:: Scopo        : Esporta con bcp le righe del backup IN_CORSO
::                (dbo.fn_Audit_Da_Esportare), le comprime in
::                <cartella>\Audit_YYYYMMDD.zip e registra l'esito con
::                dbo.Registra_Export_Audit_Backup.
:: Chiamato da  : step 3 del job AUDIT_BCK_DAILY (CmdExec, account del servizio
::                SQL Server Agent); copia in C:\Users\{{ACCOUNT_SYS}}\.
:: Prerequisiti : sqlcmd e bcp nel PATH; WinRAR; login SQL bcp_audits
::                (install/50_permessi_bcp_audits.sql); cartella degli archivi.
:: Parametri    : %1 cartella di output (facoltativa; predefinita {{DRIVE_BACKUP}}).
:: Uscite       : 0 export registrato come ESPORTATO, oppure nessun backup
::                  IN_CORSO (l'esito lo valuta lo step 5)
::                1 export FALLITO o registrazione non riuscita
::                2 errore iniziale (cartella assente, lettura del backup aperto
::                  non riuscita, zip omonimo non rinominabile): nessun export
:: Note         : flusso: 1) cartella di output; 2) id e giorno del backup
::                IN_CORSO; 3) zip omonimo rinominato in
::                Audit_YYYYMMDD_prec_<id>.zip, mai cancellato (rar a aggiungerebbe
::                i file a un archivio esistente); 4) export bcp in formato
::                nativo; 5) righe esportate lette dal log di bcp; 6) compressione
::                con rar -ep, senza percorso interno; 7) registrazione
::                dell'esito, anche in caso di errore. Nel codice le sigle R2 e R3
::                indicano i vincoli dei punti 6 e 3. sqlcmd sempre con -b.
::                Niente espansione ritardata: un "!" nella credenziale verrebbe
::                alterato. La credenziale di bcp_audits in questo file e' il
::                segnaposto ***: la copia eseguita dal job contiene quella reale.
:: ============================================================

setlocal EnableExtensions DisableDelayedExpansion

set "SERVER={{ISTANZA_PRINCIPALE}}"
set "DB=dbSERVER_MONITOR"
set "UTENTE=bcp_audits"
set "PWD_BCP=***"
set "RAR=%ProgramFiles%\WinRAR\rar.exe"

set "DIR_OUT=%~1"
if "%DIR_OUT%"=="" set "DIR_OUT={{DRIVE_BACKUP}}"

set "ID="
set "GIORNO="
set "BCP_RC=NULL"
set "RAR_RC=NULL"
set "RIGHE=NULL"
set "DIM=0"

:: --- 1) Cartella di output ---
if not exist "%DIR_OUT%\" goto :ERRORE_CARTELLA

:: --- 2) Backup aperto: id e giorno (YYYYMMDD) ---
set "TMP_ID=%DIR_OUT%\audit_backup_aperto.tmp"
if exist "%TMP_ID%" del "%TMP_ID%"

sqlcmd -S "%SERVER%" -U "%UTENTE%" -P "%PWD_BCP%" -d "%DB%" -h -1 -W -b -s ";" -o "%TMP_ID%" -Q "SET NOCOUNT ON; SELECT TOP (1) id_backup, CONVERT(CHAR(8), giorno, 112) FROM dbo.AUDIT_BACKUP_LOG WHERE stato = 'IN_CORSO' ORDER BY id_backup DESC;"
if errorlevel 1 goto :ERRORE_LETTURA

for /f "usebackq tokens=1,2 delims=;" %%A in ("%TMP_ID%") do (
    set "ID=%%A"
    set "GIORNO=%%B"
)

if "%ID%"=="" goto :NESSUN_BACKUP

echo %ID%| findstr /r "^[0-9][0-9]*$" >nul
if errorlevel 1 goto :ERRORE_LETTURA
echo %GIORNO%| findstr /r "^[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]$" >nul
if errorlevel 1 goto :ERRORE_LETTURA

del "%TMP_ID%"

echo Backup aperto: id %ID%, giorno %GIORNO%, cartella %DIR_OUT%

set "OUT=%DIR_OUT%\Audit_%GIORNO%.bcp"
set "ZIP=%DIR_OUT%\Audit_%GIORNO%.zip"
set "LOG=%DIR_OUT%\Audit_%GIORNO%.log"
set "LOG_RAR=%DIR_OUT%\Audit_%GIORNO%_rar.log"
set "ZIP_PREC=Audit_%GIORNO%_prec_%ID%.zip"

:: --- 3) File omonimi. Lo zip NON si cancella: si rinomina. rar a aggiungerebbe
::        i file a un archivio esistente (R3), quindi senza rinomina non si procede ---
if not exist "%ZIP%" goto :PULIZIA
if exist "%DIR_OUT%\%ZIP_PREC%" goto :ERRORE_ZIP
ren "%ZIP%" "%ZIP_PREC%"
if errorlevel 1 goto :ERRORE_ZIP
:: la rinomina si verifica sui file, non solo sul codice di uscita di ren
if exist "%ZIP%" goto :ERRORE_ZIP
if not exist "%DIR_OUT%\%ZIP_PREC%" goto :ERRORE_ZIP
echo Zip omonimo conservato come %ZIP_PREC%

:PULIZIA
if exist "%OUT%" del "%OUT%"
if exist "%LOG%" del "%LOG%"
if exist "%LOG_RAR%" del "%LOG_RAR%"

:: --- 4) Export bcp in formato nativo dalla funzione ---
bcp "SELECT event_time, action_id, succeeded, session_id, server_principal_name, database_name, object_name, [statement], ID FROM dbSERVER_MONITOR.dbo.fn_Audit_Da_Esportare(%ID%)" queryout "%OUT%" -S "%SERVER%" -U "%UTENTE%" -P "%PWD_BCP%" -n -o "%LOG%"
set "BCP_RC=%errorlevel%"
echo Codice di uscita bcp: %BCP_RC%

if not "%BCP_RC%"=="0" goto :REGISTRA
if not exist "%OUT%" goto :REGISTRA

:: --- 5) Righe esportate: ULTIMA riga del log che inizia con un numero e non
::        contiene "bulk-copied". Il log passa da type, che lo converte se e' Unicode ---
for /f "tokens=1" %%R in ('type "%LOG%" ^| findstr /r /c:"^[0-9]" ^| findstr /v /i /c:"bulk-copied"') do set "RIGHE=%%R"

echo %RIGHE%| findstr /r "^[0-9][0-9]*$" >nul
if errorlevel 1 set "RIGHE=NULL"

for %%F in ("%OUT%") do set "DIM=%%~zF"
if "%DIM%"=="0" set "RIGHE=NULL"

echo Righe esportate rilevate: %RIGHE%

:: --- 6) Compressione: il .bcp nello zip senza percorso interno (R2) ---
"%RAR%" a -ep "%ZIP%" "%OUT%" > "%LOG_RAR%" 2>&1
set "RAR_RC=%errorlevel%"
echo Codice di uscita rar: %RAR_RC%

if not "%RAR_RC%"=="0" goto :REGISTRA
if exist "%ZIP%" del "%OUT%"

:REGISTRA
:: --- 7) Registrazione dell'esito, sempre: ESPORTATO oppure FALLITO (errore 50014) ---
sqlcmd -S "%SERVER%" -U "%UTENTE%" -P "%PWD_BCP%" -d "%DB%" -b -Q "EXEC dbo.Registra_Export_Audit_Backup @id_backup = %ID%, @codice_bcp = %BCP_RC%, @righe_esportate = %RIGHE%, @codice_rar = %RAR_RC%, @file_zip = N'%ZIP%';"
if errorlevel 1 goto :ERRORE_EXPORT

echo OK export registrato: %ZIP%
endlocal
exit /b 0

:NESSUN_BACKUP
if exist "%TMP_ID%" del "%TMP_ID%"
echo Nessun backup IN_CORSO: nessuna azione. L'esito lo valuta lo step 5.
endlocal
exit /b 0

:ERRORE_CARTELLA
echo ERRORE: la cartella di output non esiste: %DIR_OUT%
endlocal
exit /b 2

:ERRORE_LETTURA
echo ERRORE: lettura del backup aperto non riuscita o valori non validi. Risposta di sqlcmd:
if exist "%TMP_ID%" type "%TMP_ID%"
if exist "%TMP_ID%" del "%TMP_ID%"
endlocal
exit /b 2

:ERRORE_ZIP
echo ERRORE: esiste gia' %ZIP% e non e' stato possibile rinominarlo in %ZIP_PREC%. Nessun export eseguito: il backup %ID% resta IN_CORSO e lo chiude come FALLITO lo step 4.
endlocal
exit /b 2

:ERRORE_EXPORT
echo ERRORE: export FALLITO o registrazione non riuscita. Vedere dbo.AUDIT_BACKUP_LOG e il log %LOG%.
endlocal
exit /b 1
