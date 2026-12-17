# EasyFlow · Audit UX e affidabilità · Fase A

## Fase B · Stato sulla [PR 18](https://github.com/Natizh/EasyFlow/pull/18)

Tutte le nove proposte sono state approvate e implementate. Le descrizioni e i numeri di riga nella fase A si riferiscono al codice precedente, bcf96d2. I commit 58b1d77 e 2adcdf3 contengono le correzioni. Stato IMPLEMENTED in attesa di verifica interattiva su Mac. Nessun aggiornamento dello schema o della versione distribuita.

|ID|File modificati sotto Sources/EasyFlow|Intervento e test di regressione|Rischio da controllare|
|---|---|---|---|
|DATA-001|Reminders/EventKitRemindersAdapter.swift, RemindersSyncCoordinator.swift, Database/WorkspaceRepository.swift|Solo due assenze valide nella stessa lista. Controllo transazionale della seconda. missingRequiresValidEvidence, legacyMissingMarker|Un elenco originale non disponibile sospende il sync. Provare revoca e ripristino M1|
|BUG-001|Views/AppShellViewModel.swift, Reminders/RemindersSyncCoordinator.swift, Database/WorkspaceRepository.swift|Richiesta dopo commit locale e passaggio finale accorpato. workspaceDrivesSync, trailingPass|Tempi iCloud e notifiche ravvicinate M2|
|BUG-002|Reminders/RemindersSyncCoordinator.swift, Settings/SettingsView.swift|Errori parziali mantengono Retry visibile. createRetry, purgedTaskDeleteRetry|Verificare testo e conflitti M2|
|DATA-002|Views/AppShellViewModel.swift, MainPanelView.swift, App/EasyFlowMain.swift|Scritture seriali, errore recuperabile e uscita bloccata. recoverEdits, captureCommitFailure|Le riprove vivono in memoria fino a successo o scarto. Provare Quit e aggiornamento M3|
|REDUNDANT-001|Views/PersistedEditors.swift, Database/WorkspaceRepository.swift|Confronto con valore iniziale e normalizzato. titleBaseline|Titolo remoto durante focus, M4|
|BUG-003|Edge/PanelStateMachine.swift, App/AppShellCoordinator.swift|Ultimo clic differito e rivalidato. deferredClick|Trasferimento focus e cambio Space M5|
|FLOW-001|Views/AppShellViewModel.swift, MainPanelView.swift|Conservazione separata del titolo per ogni Step fallito. recoverEdits|Controllare Retry dopo cambio task M3|
|EDGE-001|Views/AppShellViewModel.swift, MainPanelView.swift|Identità del composer e blocco durante submit. taskSession|Provare Esc e riapertura M4|
|PERF-001|Database/WorkspaceRepository.swift|Proiezione attiva nell’osservazione, storico conservato. activeChildren|Profilare memoria e latenza con Instruments M8|

La [prima CI macOS](https://github.com/Natizh/EasyFlow/actions/runs/50082606955) ha superato build, 203 test e packaging sul commit 58b1d77. I test sono in Tests/EasyFlowTests/RemindersSyncTests.swift e WorkspaceReliabilityTests.swift. I due test aggiunti in 2adcdf3 sono legacyMissingMarker e captureCommitFailure. Per l’esito sul commit corrente consultare i [controlli della PR](https://github.com/Natizh/EasyFlow/pull/18/checks).

Sul ramo corretto la sonda Swift ha verificato anche consegna singola del clic e scarto del target inattivo. La seconda prova SQLite Linux ha letto 9 righe pertinenti invece di 10.000 e preservato inbox e immagini. Mediane di 11 esecuzioni con fixture indicizzata e fetch Python, 0,306 ms contro 22,638 ms. Il confronto riguarda solo il carico sintetico. Le prestazioni dell’app restano da misurare.

## Fase A · Evidenze prima degli interventi

## A. Sintesi

Prima proteggere i dati sincronizzati, poi rendere affidabili salvataggio e ripresa. Un errore di aggiornamento può contribuire alla conferma di una cancellazione esterna. Una modifica locale può restare in attesa anche con stato Connected. Durante l'uso quotidiano pesano soprattutto la mancanza di un percorso di recupero visibile, la riscrittura del titolo al semplice passaggio del focus e il clic sul banner perso con una finestra ausiliaria aperta.

Preservare la cattura rapida per revisione, l'identità delle note spostate, l'ordine indipendente dall'effort e la distinzione tra Step completato e task terminato. Nessun motivo documentato per aggiungere una terza finestra, un cestino o una conversione automatica nota → task. Copertura di 19 aree con analisi statica e prove selettive. Restano aperte le verifiche native. Nessuna correzione applicata.

## B. Ambiente e metodo

Natizh/EasyFlow, checkout work, HEAD bcf96d2f1f17811e5db27c5d4e834c621c5c0bc0 coincidente con origin HEAD alla verifica. Stato iniziale pulito. Debian 13 x86_64, Swift 6.2.3 con firma verificata, SwiftPM, clang, gcc, make, zsh, Python SQLite, Swift Testing, XCTest Linux e LLDB nella toolchain. Desktop Linux senza Xcode, xcodebuild, AppKit, SwiftUI, EventKit, Instruments o automazione macOS. Nessun avvio, screenshot, test visivo, accesso a dati personali o profilazione dell'app.

Confrontati PRODUCT_SPEC, guide UX, dati, sincronizzazione, aggiornamenti e audit accessibilità con ingressi, viste, coordinatori, repository e test. Storia rilevante a94344c per Spaces, caeaaf3 e 2a9d859 per focus, 76182f3 per updater. GitHub Actions API ha restituito CI success per bcf96d2 sul workflow macos-15. Nessun conteggio di test dedotto da tale stato.

Eseguiti git status -sb, git log, git diff --check, swift package resolve --force-resolved-versions (GRDB 7.11.1), swiftc -frontend -parse sui sorgenti e test, zsh -n per ogni script. Cache spostata fuori checkout dopo errore di sola lettura. Il tentativo di compilare PanelStateMachineTests isolatamente si è fermato per dipendenze mancanti tra cui AppShellCoordinator e ReminderSchedulePolicy. Nessun test di quella suite eseguito. Il pacchetto temporaneo ridotto ha compilato PanelStateMachine e ReorderLogic con i tre test originali di riordino, tutti superati due volte.

Riproduzione dalla radice cloud e output essenziale delle sonde, con dati sintetici.

```sh
bash /workspace/.easyflow-tools/check-linux.sh
bash docs/audits/easyflow-ux/diagnostics/run.sh
python3 docs/audits/easyflow-ux/diagnostics/storage.py
```

```text
Test run with 3 tests in 1 suite passed
order 22960
cycles 100
banner B with settings, commands [] still A true
sync 3
0 0 0
100 100 10
10000 10000 10
rollback + reopen OK
```

La sonda stampa il caso anomalo anche se il processo termina con successo. La verifica funzionale di quel caso è FAIL. Il database ridotto rappresenta solo la selezione delle righe, senza migrazioni GRDB.

## C. Quadro delle proposte

Stime qualitative senza telemetria. Frequenza, impatto, confidenza, complessità e rischio di ogni scheda sono riportati qui. Nessuna evidenza RUNTIME.

|ID|Categoria|Priorità|Problema|Frequenza|Impatto|Evidenza|Confidenza|Complessità|Rischio|
|---|---|---|---|---|---|---|---|---|---|
|DATA-001|Integrità|P1|Assenza confermata con prove insufficienti|ignota|alto|STATIC|alta|media|alto|
|BUG-001|Sync|P1|Modifiche locali senza impulso di export|frequente se collegato|alto|STATIC|alta|media|alto|
|BUG-002|Recupero|P1|Connected nasconde errori per elemento|occasionale|alto|STATIC|alta|media|medio|
|DATA-002|Salvataggio|P1|Uscita consentita dopo scrittura fallita|rara|alto|STATIC|alta|media|alto|
|REDUNDANT-001|Semplificazione|P2|Focus sul titolo genera modifica|frequente con Tab|medio|STATIC|alta|piccola|medio|
|BUG-003|Navigazione|P2|Banner consumato senza cambio contesto|occasionale|medio|SIMULATED, STATIC|alta per logica|media|medio|
|FLOW-001|Inserimento|P2|Titolo Step perso dopo errore|rara|medio|STATIC|alta|piccola|medio|
|EDGE-001|Concorrenza|P2|Conferma precedente può chiudere nuovo inserimento|ignota|medio|STATIC, HYPOTHESIS|media|piccola|medio|
|PERF-001|Prestazioni|P3|Lettura dello storico a ogni snapshot completo|ignota|medio|STATIC, SIMULATED, HYPOTHESIS|media|media|medio|

## D. Schede dettagliate

Percorsi relativi a Sources/EasyFlow salvo indicazione. Le prove M sono specificate nella sezione H.

### DATA-001 · Due assenze attendibili · IMPLEMENTED

Un update fallisce → markSyncFailure incrementa retryCount → al primo elenco senza l'ID il controllo > 0 consente confirmExternalDeletion. Anche un conflitto può precedere l'assenza. EventKitRemindersAdapter.swift 62–70, 163–171 in Reminders traduce calendario non trovato o risposta nil in lista vuota. Reminders/RemindersSyncCoordinator.swift 175–193 e 242–246 non distinguono il motivo del retry. Database/WorkspaceRepository.swift 803–828 e 1028 ss. applica soft delete e retention. Oltre cinque eliminazioni è possibile l'espulsione permanente di contenuti precedenti. Nessuna perdita reale osservata.

Richiedere due assenze consecutive su snapshot validi dello stesso elenco, interrompere la riconciliazione se la lettura è indeterminata, azzerare la sequenza alla ricomparsa. Controllare soltanto lastErrorCode non copre letture invalide. Accettazione M1 con update fallito, nil, cambio elenco e ricomparsa senza eliminazioni spurie, due vere assenze ancora efficaci. Conservare tombstone e test conservativeExternalDeletion.

### BUG-001 · Export dopo la scrittura · IMPLEMENTED

Avvio già sincronizzato → crea, rinomina, completa o elimina localmente → la mutazione resta registrata. Views/AppShellViewModel.swift 146–180, 528–605 e 876–889 aggiorna lo snapshot senza richiamare synchronize. Reminders/RemindersSyncCoordinator.swift 28–84 parte su avvio, permesso, Retry o evento esterno. EventKitRemindersAdapter.swift 112–126 osserva EKEventStoreChanged. Una seconda richiesta durante sync viene ignorata. Tests/EasyFlowTests/RemindersSyncTests.swift 319–348 invoca esplicitamente synchronize, quindi non copre il collegamento UI.

Segnalare dopo commit le sole mutazioni locali del nucleo sincronizzato e accorpare richieste concorrenti con un passaggio finale. Evitare polling e cicli sulle scritture importate. M2 deve propagare le quattro azioni senza riavvio né stimolo esterno, anche durante sync lenta, senza duplicati o export di effort.

### BUG-002 · Recupero degli errori parziali · IMPLEMENTED

Creazione remota fallita → errore registrato → reconcile termina normalmente → stato connected → Retry sparisce. Reminders/RemindersSyncCoordinator.swift 102–110, 158–175, 188–193, Settings/SettingsView.swift 89–99. Il test createRetry in Tests/EasyFlowTests/RemindersSyncTests.swift 365–380 attende connected e forza manualmente il secondo giro.

Separare disponibilità dell'account da esito delle operazioni. Mostrare uno stato sintetico recuperabile e mantenere Retry per errori transitori. Per conflitti evitare sovrascritture automatiche. Alternativa minima, rendere sempre disponibile il comando senza dettaglio, meno informativa. M2 deve mostrare errore finché pendente e tornare regolare dopo una sola creazione riuscita. Adeguare le aspettative di stato solo in fase B.

### DATA-002 · Chiusura e scritture non riuscite · IMPLEMENTED

Modifica titolo o Description → Quit → flush degli editor → errore del repository. Views/AppShellViewModel.swift 512–526 e 548–570 attende Task<Void, Never> che gestiscono gli errori con errorMessage. Il risultato controlla solo cattura e immagini pendenti. Windows/PanelPresentationCoordinator.swift 607–612 e App/EasyFlowMain.swift 38–50 possono autorizzare l'uscita a composer vuoto. L'avviso attuale riguarda solo Quick Note.

Conservare esito e valore recuperabile delle modifiche non salvate per entità, distinguendo gli errori già risolti. Un flag globale lascerebbe blocchi obsoleti. M3 deve impedire quit con edit fallito, permettere riprova e consentire uscita dopo salvataggio. Ripetere sul percorso di aggiornamento senza sostituire il bundle.

### REDUNDANT-001 · Tab senza modifica · IMPLEMENTED

Titolo task → Tab senza digitare → onSave → update, aggiornamento timestamp e pendingMutation. Views/PersistedEditors.swift 22–30, Views/SecondaryPanelView.swift 232–234, Database/WorkspaceRepository.swift 91–130 e 999–1025. Il testo in focus non segue aggiornamenti esterni. Una rinomina ricevuta nel frattempo rischia di essere sovrascritta anche senza edit intenzionale.

Confrontare con il valore iniziale della sessione e ignorare titoli normalizzati identici nel repository, preservando eventuali altre modifiche nella stessa chiamata. M4 deve lasciare timestamp e sync invariati con Tab o Invio senza edit, conservare B ricevuto mentre A era in focus e salvare una vera rinomina una sola volta.

### BUG-003 · Banner durante Settings · IMPLEMENTED

A aperta → Settings → banner B → clic. Windows/PanelPresentationCoordinator.swift 111–119 e 560–565 ritira il banner prima del callback. App/AppShellCoordinator.swift 60–66 e 278–305 restituisce successo per task attivo. Edge/PanelStateMachine.swift 178–198 ignora l'apertura durante la presentazione ausiliaria. La sonda conferma zero comandi e contesto A. Il focus AppKit finale è da osservare.

Accodare l'intenzione esplicita fino alla chiusura dell'ausiliaria e riconvalidare B, oppure rinviare la presentazione del banner. M5 deve aprire B una volta sola senza sottrarre focus all'editor e scartare task nel frattempo completati. Provare anche anteprima immagini.

### FLOW-001 · Recuperare New step · IMPLEMENTED

Invio → Views/SecondaryPanelView.swift 301–307 e 338–343 svuota il campo subito. Views/AppShellViewModel.swift 636–642 riporta l'errore senza ripristinare il titolo. Database/WorkspaceRepository.swift 201–215 può rifiutare l'operazione. Conservare il testo per task e tentativo fino alla conferma, consentendo inserimenti successivi. Alternativa più semplice, attendere il successo prima di svuotare, con possibile rallentamento. M3 deve recuperare il titolo su errore, senza duplicarlo o sostituire il successivo.

### EDGE-001 · Invii sovrapposti · IMPLEMENTED

Con DB lento, Invio su A → Esc → + → digitare B prima del ritorno di A. Views/MainPanelView.swift 102–108 e 222–251, Views/AppShellViewModel.swift 243–266 e 528–545. Cancel azzera la protezione, il completamento precedente pulisce lo stato condiviso. La finestra temporale effettiva non è misurata. Identificare ogni sessione o bloccare temporaneamente la riapertura. M4 deve mantenere B e creare A al massimo una volta, anche con doppio Invio. Esc prima dell'invio deve ancora annullare.

### PERF-001 · Storico e snapshot · IMPLEMENTED

Completare attività con Steps → aprire nuovi contenuti. Database/WorkspaceRepository.swift 143–159 e 831–873 limita a cinque la cronologia visualizzata ma legge tutti gli Step e le note non eliminati, inclusi quelli di genitori completati. La proiezione SQLite con dieci genitori attivi legge 10.000 Step contro dieci necessari per gli attivi. Non misura durata, RAM o scatti dell'app.

Profilare prima di cambiare. Se il costo è significativo limitare le letture ai genitori necessari mantenendo inbox, anteprime e dati storici. Alternativa, caricamento lazy con rischio di ritardo al passaggio del puntatore. M8 richiede confronto a parità di contenuti, meno righe materializzate e nessuna regressione funzionale.

## E. Semplificazioni

- REDUNDANT-001. Il salvataggio su perdita di focus protegge le modifiche quando il puntatore cambia contesto. Eliminare soltanto la scrittura identica riduce mutazioni inutili. Togliere l'intero callback penalizzerebbe chi usa Tab e non preme Invio. Il solo confronto nel DB è meno invasivo ma non protegge da testo remoto più recente.
- BUG-002. Nascondere Retry rende pulito lo stato connesso, ma confonde connettività e completamento. Riutilizzare la riga corrente con un solo comando contestuale evita nuove finestre. Si perde la brevità di Connected durante un errore. Un dettaglio espandibile sarebbe più discreto ma meno evidente.
- BUG-003. Ritardare il banner evita la competizione tra due superfici. Si perde puntualità per chi tiene aperte le impostazioni. Accodare solo il clic mantiene la cadenza, con rischio di apertura tardiva. Non eliminare le alternative da tastiera al drag né i controlli accessibili del righello.

## F. Uso quotidiano

|Caso|Oggi|Proposta|Compromesso|
|---|---|---|---|
|BUG-001|Creare e attendere un evento esterno, talvolta chiudere e riaprire|Stessa creazione, zero gesti di recupero in condizioni normali|Accorpare invii ravvicinati|
|BUG-002|In Settings con errore parziale il comando manca|Un clic Retry quando recuperabile|Una riga più informativa|
|BUG-003|Clic perso, chiusura Settings, ricerca manuale del task|Un clic e chiusura Settings già prevista|Riconvalidare il target|
|FLOW-001|Riscrivere il titolo e confermare|Confermare di nuovo il testo recuperato|Separare tentativi successivi|
|REDUNDANT-001|Tab e scrittura|Stesso Tab, zero scritture se invariato|Confronto con baseline|

Nessun risparmio temporale misurato.

## G. Copertura

La [matrice completa](TEST_MATRIX.md) è parte del rapporto. Riporta per ogni scenario metodo, risultato, prova e verifica aperta.

|Funzione|Scenario|Metodo|Atteso|Esito|Stato|Prova|Resta|
|---|---|---|---|---|---|---|---|
|Pannelli|Clic con Settings|Swift|B|A|FAIL|SIMULATED|M5|
|Ordine|Tutti gli indici validi|Swift|Ordine stabile|22.960 conformi|PASS|SIMULATED|M5|
|Sync|Merge e conflitto|Swift|Tre decisioni|Tre conformi|PASS|SIMULATED|M1–M2|
|Persistenza|Rollback|SQLite|Testo integro|Riapertura riuscita|PARTIAL|SIMULATED|M3, M8|
|GUI|Focus e aspetto|Lettura|Navigazione coerente|Nessuna esecuzione|BLOCKED|STATIC|M5–M7|

## H. Checklist locale macOS

Usare esclusivamente VM o account sacrificabile senza iCloud personale, profilo, preferenze, database, notifiche e lista EventKit di prova separati. Verificare i percorsi effettivi prima del lancio, negare EventKit finché non isolato. Nessun aggiornamento o disinstallazione di copie reali. Acquisire solo ID sintetici, conteggi ed errori privi di contenuto. Tutte le prove sotto sono **non eseguite localmente su Mac**.

|Ordine e ID|Preparazione e azioni|Atteso e segnale di errore|Evidenza e automazione|
|---|---|---|---|
|M1 DATA-001|Mac con Swift 6, dalla radice eseguire bash docs/audits/easyflow-ux/diagnostics/native.sh. Replica temporanea da git archive con fake e DB in memoria. Ripetere con nil, ricomparsa e due assenze valide|Prima assenza dopo errore mantiene A. Fallisce se sparisce. Solo seconda assenza valida elimina|Output Swift Testing e conteggi. Script non validato su Mac, automatizza il primo caso. Eseguire anche conservativeExternalDeletion|
|M2 BUG-001/002|Adapter isolato senza eventi, attendere Connected, creare A, rinominare, completare, eliminare. Ripetere con risposta lenta e failCreateCount=1, aprire Settings|Ciascuna modifica arriva una volta. Errore visibile con Retry. Fallisce se serve riavvio o appare Connected senza recupero|Contatori fake e screenshot stato. Automatizzabile con Swift Testing|
|M3 DATA-002, FLOW-001|Fixture con errore di scrittura iniettato. Inviare Step, digitare il successivo. Modificare Description e premere ⌘Q, poi ripristinare scrittura e riprovare|Testi recuperabili, nessuna uscita prematura. Fallisce se spariscono, duplicano o restano bloccati|Video e risultato flush, test ViewModel più prova UI|
|M4 REDUNDANT-001, EDGE-001|Titolo A, Tab senza edit, ripetere con rename B da fake. Poi ritardare inserimento A, Invio, Esc, +, digitare B, rilasciare A|Nessuna mutazione spuria, B preservato. Falliscono timestamp alterato o campo cancellato|Prima/dopo dei metadati e video. Automatizzabile con barriera di test|
|M5 BUG-003, regressioni focus|Rendere B primo idoneo, aprire A e Settings, attendere banner, cliccare B, chiudere Settings. Ripetere con anteprima e B completato. Fare 20 ingressi per lato con cambio Space, fullscreen, monitor negativo, drag interrotto e rientro|B attivo aperto una volta, obsoleto ignorato. Nessun salto di Space, focus nascosto o pannello orfano|Video, log fullscreen di sviluppo, automazione parziale tramite eventi|
|M6 FLOW-001, DATA-002|Profilo vuoto, incollare due PNG e Unicode multilinea, Invio, spostare su A, aprire anteprima, Esc. Completare Step e poi A. Creare sei task di prova, eliminarli e riavviare|Stesso ID e file, ordine stabile, Step resta in posizione, A nei recenti, cinque eliminati conservati. Fallisce perdita o duplicazione|Snapshot DB sintetico e conteggi file. GRDB automatizzabile, focus manuale|
|M7 regressioni BUG-003 e DATA-002|Mac 14 e 26, VoiceOver e tastiera. Tab avanti/indietro, modificare righelli ai limiti, tema e densità, ridurre movimento e trasparenza. Riaprire, provare login in VM, annullare rimozione, usare scenari updater sviluppo|Focus annunciato una volta, dimensioni valide e persistenti, Glass solo dove disponibile. Nessun install automatico. Rollback da provare solo con fixture firmata isolata|Registrazione AX, schermate e log innocui. Manuale e test UpdateSecurity|
|M8 PERF-001|DB temporaneo GRDB con 0, 100, 10.000 task e dieci attivi dove possibile. Ripetere 30 edit e passaggi A/B, poi 5 minuti nascosto|Confrontare righe, latenza e allocazioni. Crescita persistente o blocchi ripetibili richiedono indagine|Instruments Time Profiler, Allocations, Energy e trace SQL senza valori. Fixture automatizzabile|

## I. Roadmap

1. Protezione critica dei dati. Riprodurre DATA-001 prima di aumentare la frequenza sync. Nessun P0 dimostrato. In parallelo verificare DATA-002.
2. Alto impatto quotidiano. Coordinare BUG-001 e BUG-002 con gestione delle mutazioni locali e dei retry. Prima ridurre gli eventi spuri di REDUNDANT-001.
3. Interventi circoscritti. FLOW-001 ed EDGE-001 condividono il problema della risposta asincrona. Validarli insieme a DATA-002. Per BUG-003 scegliere una sola politica dopo M5.
4. Semplificazioni. Preservare i percorsi accessibili e rimuovere soltanto le scritture ridondanti. Nessun ridisegno visivo suggerito senza M7.
5. Prestazioni e rifiniture facoltative. PERF-001 solo dopo M8. Rimandare ogni giudizio su animazioni, contrasto e scorrimento alla sessione nativa.

Per lo stato aggiornato vedere la sezione Fase B in apertura.
