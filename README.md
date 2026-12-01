# SQL Server Monitoring

Monitoraggio di un'istanza SQL Server costruito con soli oggetti nativi: audit delle operazioni con backup giornaliero verificato, storico SCD2 di utenti e permessi, raccolta giornaliera delle metriche e un report mattutino via mail con un semaforo per ogni controllo.

Fa parte del track **SQL Server Native**: soluzioni costruite solo con il motore SQL Server, T-SQL e SQL Server Agent, senza strumenti esterni.

## In breve

| | |
|---|---|
| **Cosa fa** | Registra chi fa che cosa sull'istanza, conserva lo storico di login e permessi, raccoglie ogni giorno le metriche dell'istanza e le riassume in una mail ogni mattina |
| **Quando usarla** | Istanze da sorvegliare senza uno strumento di monitoraggio dedicato, con SQL Server Agent e Database Mail disponibili |
| **Tecniche** | SQL Server Audit e `sys.fn_get_audit_file`; export con `bcp` in formato nativo; watermark e stati di avanzamento; SCD2; DMV (`sys.dm_os_wait_stats`, `sys.dm_exec_query_stats`, `sys.dm_io_virtual_file_stats`, `sys.dm_os_volume_stats`); Linked Server; catena di proprietà; mail HTML con Database Mail |
| **Requisiti** | SQL Server 2019 o successivo; SQL Server Agent; Database Mail; Linked Server verso un'istanza secondaria; WinRAR, `bcp` e `sqlcmd` sul server |
| **Licenza** | [The Unlicense](LICENSE): uso libero, senza obbligo di citazione |

## Il problema

Un'istanza SQL Server senza monitoraggio lascia senza risposta domande semplici: chi ha modificato una tabella o concesso un permesso, chi aveva accesso a un database un mese fa, quando lo spazio su disco finirà, se i job della notte sono partiti all'ora giusta e hanno impiegato il tempo di sempre.

Gli strumenti del motore forniscono i dati grezzi, ma non li conservano né li confrontano. I file di SQL Server Audit ruotano e si sovrascrivono; le DMV si azzerano al riavvio; la cronologia dei job si accorcia; i cataloghi di sicurezza mostrano solo lo stato attuale. Servono tre cose che il motore non fa da solo: storicizzare, confrontare con il passato e avvisare.

## Come funziona

Tre moduli indipendenti scrivono nello stesso database, `dbSERVER_MONITOR` (cartella `common/`), e sono eseguiti da sette job di SQL Server Agent. Il morning report legge i risultati degli altri moduli e li riassume in una mail.

Il diagramma segue la mattina dall'alto: un modulo dopo l'altro nell'ordine degli orari, fino al morning report.

```mermaid
flowchart TB
    subgraph SA["server-audit"]
        F["File .sqlaudit"] -->|"ogni 10 minuti"| T["dbo.AUDITS"]
        T -->|"06:45"| Z["Archivio giornaliero"]
    end

    subgraph UA["user-audit"]
        L["Login, ruoli e permessi<br/>delle due istanze"] -->|"08:45"| U["dbo.AUDIT_UTENTI (SCD2)"]
    end

    subgraph BL["baseline"]
        A["Alert storage<br/>ogni 5 minuti"]
        D["DMV, log e job<br/>delle due istanze"] -->|"08:55"| B["Tabelle di baseline"]
        B --> R["Morning report, 09:03"]
        A ~~~ D
    end

    Z ~~~ L
    U ~~~ A
    U --> R
    Z -. "esito dei job" .-> R
    A --> W(["Mail di alert"])
    R --> H(["Mail con 7 semafori"])
```

Lo schema mostra che cosa si trova sull'istanza principale e che cosa sta fuori.

```text
┌────────────────────────────────────────────────────────────────────────────┐
│ Istanza principale {{ISTANZA_PRINCIPALE}}                                  │
│                                                                            │
│  ┌──────────────────────────────────────────────────────────────────────┐  │
│  │ SQL Server Agent: 7 job                                              │  │
│  │                                                                      │  │
│  │ server-audit  AUDIT_TRASFERIMENTO, AUDIT_BCK_DAILY                   │  │
│  │ user-audit    AUDIT_UTENTI_MERGE                                     │  │
│  │ baseline      CHECK_DAILY, DISK_USAGE_MONITOR,                       │  │
│  │               ALERT_STORAGE, MORNING_REPORT                          │  │
│  └─────────┬────────────────────────────────────────────────────────────┘  │
│            │ EXEC                                                          │
│  ┌─────────▼────────────────────────────────────────────────────────────┐  │
│  │ dbSERVER_MONITOR (common)                                            │  │
│  │                                                                      │  │
│  │ server-audit  dbo.AUDITS, dbo.AUDIT_BACKUP_LOG                       │  │
│  │ user-audit    dbo.AUDIT_UTENTI                                       │  │
│  │ baseline      tabelle di baseline, dbo.DISK_USAGE_LOG,               │  │
│  │               dbo.Mail_Morning_Report                                │  │
│  └──────────────────────────────────┬────────────────────────┬──────────┘  │
│                                     │ sp_send_dbmail         │             │
│  ┌────────────────────┐  ┌──────────▼───────────┐  ┌─────────▼──────────┐  │
│  │ Server Audit       │  │ msdb: Database Mail  │  │ Linked Server      │  │
│  │ AuditPrincipale    │  │ {{PROFILO_MAIL}}     │  │ {{IP_SECONDARIA}}  │  │
│  └─────────┬──────────┘  └──────────┬───────────┘  └─────────┬──────────┘  │
│            │ file .sqlaudit         │                        │             │
└────────────┼────────────────────────┼────────────────────────┼─────────────┘
             │                        ▼                        │
 ┌───────────▼───────────┐   mail: report, alert    ┌──────────▼─────────────┐
 │ Cartelle del server   │        ed errori         │ Istanza secondaria     │
 │ {{DRIVE_AUDIT}}       │                          │ {{ISTANZA_SECONDARIA}} │
 │   file di audit       │                          └────────────────────────┘
 │ {{DRIVE_BACKUP}}      │
 │   archivi giornalieri │
 └───────────────────────┘
```

La giornata del monitoraggio:

| Quando | Job | Modulo | Cosa fa |
|---|---|---|---|
| Ogni 10 minuti | `AUDIT_TRASFERIMENTO` | server-audit | Carica in `dbo.AUDITS` gli eventi dei file di audit, cancella i file letti, elimina i duplicati |
| Ogni 5 minuti | `ALERT_STORAGE` | baseline | Invia una mail se lo spazio occupato del volume dei dati supera la soglia |
| 06:45 | `AUDIT_BCK_DAILY` | server-audit | Esporta in un archivio gli eventi del giorno precedente e, verificato l'export, li cancella da `dbo.AUDITS` |
| 08:45 | `AUDIT_UTENTI_MERGE` | user-audit | Aggiorna lo storico SCD2 di login, ruoli e permessi delle due istanze |
| 08:55 | `CHECK_DAILY` | baseline | Otto raccolte: peso di database e tabelle, attese, query più costose, errori del log, esiti dei job, scritture di TempDB, ultimo avvio dell'istanza |
| 09:00, e ogni 10 minuti dalle 17:45 alle 04:00 | `DISK_USAGE_MONITOR` | baseline | Storico dell'occupazione dei volumi |
| 09:03 | `MORNING_REPORT` | baseline | Compone e invia il report mattutino |

Gli orari della mattina sono in sequenza: il report delle 09:03 legge dati raccolti pochi minuti prima.

## Moduli

| Modulo | Cosa fa | Oggetti principali | Cartella |
|---|---|---|---|
| common | Database del monitoraggio, condiviso dai moduli | Database `dbSERVER_MONITOR` | [`common/`](common/) |
| server-audit | Audit delle operazioni sull'istanza, trasferimento continuo in tabella e backup giornaliero verificato | Server Audit `AuditPrincipale`, `AuditServerSpec`, modello di `AuditDBSpec`; `dbo.AUDITS`, `dbo.AUDIT_BACKUP_LOG`; 7 procedure e una funzione; utente `bcp_audits`; job `AUDIT_TRASFERIMENTO`, `AUDIT_BCK_DAILY` | [`server-audit/`](server-audit/) |
| user-audit | Storico SCD2 di login, ruoli, mapping sui database e permessi espliciti di due istanze | `dbo.AUDIT_UTENTI`, `dbo.Merge_Permessi_Utenti`; job `AUDIT_UTENTI_MERGE` | [`user-audit/`](user-audit/) |
| baseline | Raccolta giornaliera delle metriche, storico dei volumi, alert sullo storage, procedure di consultazione e morning report | 9 tabelle; 18 procedure, fra cui `dbo.Mail_Morning_Report`; job `CHECK_DAILY`, `DISK_USAGE_MONITOR`, `ALERT_STORAGE`, `MORNING_REPORT` | [`baseline/`](baseline/) |

I moduli non dipendono l'uno dall'altro, tranne il morning report, che legge `dbo.AUDIT_UTENTI` e l'esito dei job di server-audit.

## Punti tecnici per modulo

### server-audit: backup con watermark e stati

Gli eventi passano dai file `.sqlaudit` a `dbo.AUDITS`, che è una tabella di transito: ogni mattina il backup esporta gli eventi del giorno precedente e li cancella solo dopo averne verificato l'export.

- **Watermark.** Ogni backup parte dalla fine dell'ultimo backup completato: nessun buco e nessuna sovrapposizione, anche dopo un giorno fallito. Un secondo limite, il massimo `ID` presente all'apertura, esclude le righe inserite dopo.
- **Completezza.** Il backup si apre solo se `dbo.AUDITS` contiene già un evento successivo alla fine dell'intervallo: è la prova che il trasferimento ha portato in tabella tutto il giorno.
- **Giorno in ora locale, dati in UTC.** `event_time` è in UTC; il giorno di riferimento è calcolato in ora locale e convertito in UTC, quindi nei giorni del cambio d'ora l'intervallo dura 23 o 25 ore.
- **Stati.** `dbo.AUDIT_BACKUP_LOG` registra ogni backup come `IN_CORSO`, poi `ESPORTATO`, poi `COMPLETATO`, oppure `FALLITO` con la causa. Solo il passaggio a `COMPLETATO` cancella le righe e fa avanzare il watermark. Un indice univoco filtrato impedisce due backup completati per lo stesso giorno.
- **Cancellazione verificata.** Prima di cancellare si confrontano le righe attese, esportate e presenti in tabella, il codice di uscita di WinRAR e l'esistenza dell'archivio. Cancellazione e cambio di stato avvengono nella stessa transazione.
- **Trasferimento sospeso.** Il backup disabilita il job del trasferimento nel primo step e lo riabilita nell'ultimo, sempre, anche quando uno step fallisce.

### server-audit: privilegi minimi con la catena di proprietà

Il batch di export si collega con il login SQL `bcp_audits`, che nel database ha solo quattro permessi: `CONNECT`, lettura del registro dei backup, `SELECT` sulla funzione `dbo.fn_Audit_Da_Esportare` ed `EXECUTE` sulla procedura che registra l'esito. Nessun permesso su `dbo.AUDITS`. Funzione, procedura e tabelle appartengono tutte allo schema `dbo`: grazie alla catena di proprietà SQL Server controlla il permesso solo sull'oggetto chiamato. Il login legge così solo le righe del backup aperto, attraverso la funzione, e non può cancellare nulla.

### user-audit: SCD2 dei permessi su due istanze

`dbo.Merge_Permessi_Utenti` legge dai cataloghi di sistema dell'istanza principale e, attraverso il Linked Server, di quella secondaria: login, ruoli di istanza, utenti e ruoli di ogni database, permessi espliciti a livello di server, database e oggetto. Confronta la fotografia con le versioni correnti di `dbo.AUDIT_UTENTI` e chiude quelle cambiate o scomparse (`data_fine_validita`, `is_current = 0`), inserendo le nuove, in un'unica transazione. Un database che non si riesce a leggere, perché non è online o perché la lettura fallisce, resta con l'ultima versione nota invece di risultare svuotato; i record di un database eliminato invece si chiudono. Così si risponde a «chi aveva accesso a cosa, e da quando».

### baseline: raccolte isolate e morning report

Ogni raccolta è una procedura separata ed è uno step separato di `CHECK_DAILY`: una DMV che non risponde non ferma le altre raccolte. Le procedure di consultazione (`Diff_Storage`, `Diff_Wait`, `Analisi_Crescita_Tabelle`, `Analisi_Job_Fondamentali` e altre) confrontano i dati più recenti con quelli di giorni o settimane prima: crescita dei database e delle tabelle, attese raddoppiate rispetto a 7 e 30 giorni prima, job partiti in ritardo o più lenti del solito.

Il morning report esegue sette controlli: variazioni di utenti e permessi, backup dell'audit e stato del trasferimento, job da sorvegliare (orario di inizio e durata rispetto alla media storica), storage dell'istanza principale e di quella secondaria, scritture di TempDB, degrado delle attese. Ogni controllo produce un semaforo (OK, WARNING, DANGER) e un dettaglio, e gira nel proprio `TRY/CATCH`: un controllo che fallisce risulta WARNING con il messaggio di errore, e il report parte comunque. Solo un errore nell'invio della mail fa fallire il job.

## Da dove iniziare

Tre file mostrano il cuore della soluzione:

1. [`server-audit/install/43_dbo.Chiudi_Audit_Backup.sql`](server-audit/install/43_dbo.Chiudi_Audit_Backup.sql): le verifiche prima della cancellazione e il cambio di stato nella stessa transazione.
2. [`user-audit/install/20_dbo.Merge_Permessi_Utenti.sql`](user-audit/install/20_dbo.Merge_Permessi_Utenti.sql): la raccolta da due istanze e la chiusura e apertura delle versioni SCD2.
3. [`baseline/install/60_dbo.Mail_Morning_Report.sql`](baseline/install/60_dbo.Mail_Morning_Report.sql): sette controlli isolati e la composizione della mail HTML.

## Note tecniche

**Perché un database dedicato.** Tabelle e procedure del monitoraggio stanno in `dbSERVER_MONITOR`, separate dai database applicativi: hanno permessi, crescita e backup propri, e si possono spostare o eliminare senza toccare il resto dell'istanza. Gli script di `install/` iniziano con `USE dbSERVER_MONITOR`.

**Perché `xp_cmdshell`.** Due operazioni escono dal motore: la cancellazione dei file di audit già letti e la lettura dell'occupazione di tutti i volumi del server con PowerShell (`sys.dm_os_volume_stats` vede solo i volumi che ospitano file di database). Le procedure abilitano `xp_cmdshell` solo se è disattivato e lo riportano al valore di partenza, anche in caso di errore. L'alternativa è spostare queste operazioni in step di tipo PowerShell o CmdExec dei job, lasciando `xp_cmdshell` sempre disattivato: più sicuro, ma la logica si divide fra T-SQL e script esterni.

**Perché `bcp` e WinRAR.** `bcp` esporta in formato nativo il risultato della funzione `dbo.fn_Audit_Da_Esportare`: è veloce, conserva i tipi e il file si ricarica con `bcp in` in una tabella con la stessa struttura di `dbo.AUDITS`. WinRAR comprime il file e restituisce un codice di uscita che la procedura di chiusura controlla. Alternative: un database di archivio con un backup nativo, oppure la compressione con uno strumento già presente in Windows.

**Perché uno step CmdExec senza proxy.** Lo step che lancia il batch di export gira con l'account del servizio SQL Server Agent: è la configurazione più semplice. Un proxy di SQL Server Agent con una credenziale dedicata limiterebbe lo step ai soli permessi necessari su cartelle e programmi.

**Perché un Linked Server.** user-audit, la raccolta degli esiti dei job e il controllo dello storage leggono l'istanza secondaria con nomi a quattro parti, da un unico punto. L'alternativa è installare la raccolta su ogni istanza e centralizzare i dati: niente dipendenza dal Linked Server, ma più oggetti da mantenere.

**Perché `CHECK_DAILY` prosegue dopo un errore.** È un'eccezione voluta alla regola per cui gli errori devono arrivare al job: gli step 1-7 passano allo step successivo anche se falliscono, perché una raccolta che fallisce non deve fermare le altre. Il prezzo è che il job risulta riuscito anche se uno step intermedio è fallito: l'errore si legge nella cronologia degli step.

**Perché il Server Audit non ha un GUID fisso.** Un `AUDIT_GUID` scritto nello script serve quando le Database Audit Specification devono restare agganciate all'audit dopo il ripristino di un database su un'altra istanza. Qui SQL Server genera il GUID alla creazione: lo script non porta con sé un identificativo legato a un'installazione precisa.

**Gestione degli errori.** Le procedure eseguite dai job usano lo stesso schema: transazione, `TRY/CATCH`, rollback, mail di errore e rilancio con `THROW`, così lo step del job risulta fallito e la cronologia ne conserva il testo.

## Limiti

**server-audit**

- **Rilettura del file in scrittura.** A ogni giro il trasferimento rilegge anche il file che SQL Server sta scrivendo, e la deduplica toglie le copie. Alternativa: leggere solo i file chiusi, oppure ripartire dall'ultimo offset letto (`initial_file_name` e `audit_record_offset` di `sys.fn_get_audit_file`).
- **Istruzioni oltre 4.000 caratteri.** SQL Server Audit le divide in più record; `dbo.AUDITS` non conserva `sequence_number`, quindi oltre due pezzi il testo non si ricompone in modo affidabile. Alternativa: conservare la colonna.
- **Colonne dell'evento non conservate.** Schema dell'oggetto, indirizzo e applicazione del client non sono salvati. Alternativa: aggiungerli a `dbo.AUDITS` e all'export.
- **Login e logout non registrati.** La Server Audit Specification non comprende i gruppi degli accessi. Alternativa: aggiungere `SUCCESSFUL_LOGIN_GROUP`, `FAILED_LOGIN_GROUP` e `LOGOUT_GROUP`, valutando il volume di eventi.
- **Copertura di `AuditDBSpec` da mantenere a mano.** Gli accessi ai dati si registrano solo nei database in cui è stata creata la specification dal modello. Alternativa: un controllo periodico che segnali i database scoperti, oppure il gruppo di accesso ai dati a livello di istanza.
- **Archivi RAR con estensione `.zip`.** WinRAR produce sempre il formato RAR: gli archivi non si aprono con gli strumenti che leggono solo ZIP. Alternativa: usare l'estensione `.rar`, oppure uno strumento che produca un vero ZIP.
- **Credenziale del batch sul server e CmdExec senza proxy.** La copia del batch sul server contiene la credenziale di `bcp_audits`, e lo step gira con l'account del servizio dell'Agent. Alternativa: autenticazione di Windows con un account dedicato e un proxy dell'Agent.

**baseline**

- **Job sorvegliati e soglie nel codice.** L'elenco dei job da sorvegliare, con l'orario massimo atteso, è scritto in `dbo.Analisi_Job_Fondamentali`; la soglia dello storage è ripetuta in `dbo.Alert_storage` e nel report, con il volume scritto nel codice. Alternativa: una tabella di configurazione letta da tutte le procedure.
- **Due procedure quasi uguali per i volumi.** `dbo.Extract_Use_Disks` salva, `dbo.Extract_Use_Disks_Live` restituisce soltanto. Alternativa: una procedura con un parametro.
- **Medie delle attese dal riavvio.** `sys.dm_os_wait_stats` accumula dall'ultimo avvio, quindi il confronto di `dbo.Diff_Wait` si attenua quando l'istanza resta accesa a lungo. Alternativa: confrontare le differenze fra fotografie consecutive.
- **Filtro degli errori a parole fisse.** `dbo.Insert_Error_Sql` seleziona i messaggi del log con un elenco di parole. Alternativa: filtrare per numero e gravità dell'errore.
- **`CHECK_DAILY` risulta riuscito anche con uno step fallito** (vedi le note tecniche). Alternativa: un ultimo step che legga l'esito degli step del giro e fallisca se uno è fallito.

**Comuni**

- **`xp_cmdshell` gestito da due componenti senza coordinamento.** Il trasferimento dell'audit e lo storico dei volumi girano negli stessi orari notturni: se uno riporta `xp_cmdshell` al valore di partenza mentre l'altro lo sta usando, il secondo fallisce. Alternativa: un blocco applicativo (`sp_getapplock`) intorno all'uso di `xp_cmdshell`, oppure le operazioni sui file spostate negli step dei job.

## Struttura

```text
sqlserver-monitoring/
├── README.md
├── LICENSE
├── .gitignore
├── common/
│   └── install/         creazione del database dbSERVER_MONITOR
├── server-audit/
│   ├── install/         Server Audit e specification, tabelle, procedure, funzione, permessi, job
│   ├── scripts/         batch di export dello step 3 del backup
│   └── diagnostics/     controlli di copertura dell'audit e di spazio dei file e degli archivi
├── user-audit/
│   ├── install/         tabella, procedura e job dello storico SCD2
│   └── diagnostics/     query di consultazione dello storico
└── baseline/
    └── install/         tabelle, raccolte, storico dei volumi, alert, consultazione, morning report, job
```

Negli `install/` i file sono numerati per gruppi di decine, un gruppo per funzione: in baseline, per esempio, 10 tabelle, 20 raccolta, 30 storico dei volumi, 40 alert, 50 consultazione, 60 morning report, 70 job.

## Configurazione

Il repository mostra la soluzione: non contiene esempi né istruzioni di installazione passo per passo. Questa sezione elenca che cosa serve all'istanza e come si leggono i placeholder degli script.

**Requisiti dell'istanza**

- SQL Server Agent attivo; Database Mail con un profilo; un operatore di SQL Server Agent per le notifiche dei job.
- Un Linked Server verso l'istanza secondaria. Negli script il suo nome è il suo indirizzo IP, `{{IP_SECONDARIA}}`.
- La cartella dei file di audit, scrivibile dall'account del servizio SQL Server, e la cartella degli archivi.
- WinRAR, `bcp` e `sqlcmd` sul server; il batch [`server-audit/scripts/audit_bck_daily.bat`](server-audit/scripts/audit_bck_daily.bat) copiato nella cartella indicata nello step 3 di `AUDIT_BCK_DAILY`.
- Il login SQL `bcp_audits`, che nessuno script crea. La sua credenziale non compare nei file: nel batch pubblicato la variabile `PWD_BCP` vale `***` e si imposta solo nella copia sul server.

**Ordine**

1. [`common/install/`](common/install/), che crea il database.
2. [`server-audit/install/`](server-audit/install/), [`user-audit/install/`](user-audit/install/), [`baseline/install/`](baseline/install/), ognuno in ordine di nome. server-audit va installato prima del morning report: il controllo sul backup dell'audit cerca i suoi job. Lo script `12_database_audit_spec_AuditDBSpec.sql` è un modello: si esegue in ogni database di cui registrare gli accessi ai dati.

Gli script dei job terminano senza modifiche se il job esiste già o se manca l'operatore.

**Placeholder**

| Placeholder | Significato | Esempio |
|---|---|---|
| `{{ISTANZA_PRINCIPALE}}` | Istanza SQL Server principale, che ospita la soluzione. Forma `host\istanza` per un'istanza named, solo `host` per un'istanza default | `SQLHOST01\MAIN` |
| `{{ISTANZA_SECONDARIA}}` | Istanza SQL Server secondaria, letta dall'istanza principale. È anche il nome del Linked Server verso di essa: per un Linked Server di tipo SQL Server il nome è il nome di rete dell'istanza | `SQLHOST02` |
| `{{IP_PRINCIPALE}}` | Indirizzo IP del server principale | `192.0.2.10` |
| `{{IP_SECONDARIA}}` | Indirizzo IP del server secondario | `192.0.2.20` |
| `{{ACCOUNT_SYS}}` | Account di servizio o di sistema, usato come owner di oggetti di sistema. Compare come `{{DOMINIO}}\{{ACCOUNT_SYS}}` o `{{HOST_PRINCIPALE}}\{{ACCOUNT_SYS}}` | `svc_sql` |
| `{{EMAIL_UTENTE}}` | Indirizzo email dell'utente | `utente01@example.com` |
| `{{EMAIL_UTENTE_2}}` | Indirizzo email del secondo utente | `utente02@example.com` |
| `{{EMAIL_NOTIFICHE}}` | Casella mittente e destinataria delle notifiche della soluzione | `notifiche@example.com` |
| `{{PROFILO_MAIL}}` | Nome del profilo di Database Mail usato per l'invio (`@profile_name`) | `DBMail_Notifiche` |
| `{{OPERATORE_AGENT}}` | Nome dell'operatore di SQL Server Agent che riceve le notifiche dei job (`@notify_email_operator_name`) | `DBA_Notifiche` |
| `{{DRIVE_AUDIT}}` | Cartella in cui SQL Server scrive i file di audit `.sqlaudit`. L'account del servizio SQL Server deve poterci scrivere | `D:\AuditSQL` |
| `{{DRIVE_BACKUP}}` | Cartella degli archivi di backup dell'audit | `E:\AuditArchivio` |

In questa soluzione il Linked Server ha come nome l'indirizzo IP dell'istanza secondaria (`{{IP_SECONDARIA}}`); `{{ISTANZA_SECONDARIA}}` compare come etichetta dell'istanza nei dati di user-audit. `{{IP_PRINCIPALE}}` compare come etichetta dell'istanza nell'oggetto delle mail di errore e nei dati dei job. `{{ACCOUNT_SYS}}` compare nella cartella del batch, `C:\Users\{{ACCOUNT_SYS}}\`.

## Soluzioni collegate

- [`sqlserver-error-handling`](https://github.com/datavinz/sqlserver-error-handling): lo schema di gestione degli errori usato dalle procedure eseguite dai job.
- [`sqlserver-modular-cdc`](https://github.com/datavinz/sqlserver-modular-cdc): la storicizzazione SCD2 applicata a una qualsiasi tabella, con l'SQL generato da pochi parametri; user-audit la applica, scritta a mano, ai cataloghi di sicurezza.

## Crediti e licenza

**Autore:** vsupino

Distribuito con licenza The Unlicense, cioè nel pubblico dominio: vedere il file [LICENSE](LICENSE).
