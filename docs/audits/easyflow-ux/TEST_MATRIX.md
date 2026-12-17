> Risultati storici prima delle modifiche. Per le regressioni e la CI dopo gli interventi consultare la [fase B](EASYFLOW_UX_AUDIT.md). La sonda aggiornata verifica il clic differito dopo la chiusura della finestra ausiliaria. Lo script native.sh usa intenzionalmente la revisione precedente per riprodurre il problema originale.

# Matrice di prova e sessioni

Numeri riferiti a [FEATURE_INVENTORY](FEATURE_INVENTORY.md). PASS riguarda esclusivamente la prova indicata. STATIC identifica inferenze. M1–M8 rimandano alla checklist del rapporto.

|Area e scenario|Metodo|Atteso|Risultato ed evidenza|Stato|Resta|
|---|---|---|---|---|---|
|01 avvio, permessi, migrazione|CI GitHub, lettura|avvio isolato|CI success per bcf96d2, nessun lancio locale|PARTIAL|M1, M7|
|02 ingresso breve, dwell, tastiera, uscita, Space, chiusura ripetuti|Swift reale isolato|annulla oppure mostra e conserva, poi nasconde|100 cicli con precondizioni, SIMULATED|PASS|M5 per finestre|
|03 doppio display, fullscreen e focus|STATIC|stesso Space|comando reconcileActiveSpace, ordine visivo ignoto|BLOCKED|M5|
|04 Invio rapido, poi cambio app e riavvio|STATIC|una nota per revisione|coda seriale, blocco durante commit e controllo sourceDraftRevision|PARTIAL|M6|
|05–07 incolla, anteprima, drag, cancella ultima nota|STATIC|identità e ordine conservati|moveQuickNote separato dal testo, pulizia differita. Nessun test file nativo|PARTIAL|M6|
|08 A, Invio, Esc, nuova B prima della risposta|STATIC|B indipendente|reset condiviso possibile EDGE-001|PARTIAL|M4|
|09–10 titolo invariato, Tab, modifica remota|STATIC|nessuna scrittura locale|onSave incondizionato REDUNDANT-001|PARTIAL|M4|
|11 ordine valido e ID estranei|Swift Testing originale|spostamento stabile, invalidi respinti|3/3 AUTOMATED|PASS|M5 drag reale|
|11 liste 1–40, tutte le posizioni|Swift isolato|permutazione stabile con posizione corretta|22.960 casi SIMULATED|PASS|M5|
|11 drag interrotto da completamento|STATIC|nessun ordine parziale|validateOrder confronta insieme, quantità e unicità, righe 976–982|PARTIAL|M5|
|12 invio Step con DB in errore|STATIC|titolo recuperabile|campo azzerato prima della risposta FLOW-001|PARTIAL|M3|
|13 completa ultimo task mentre aperto, elimina sesto|STATIC|chiusura dettaglio, cronologia distinta|controllo activeTasks nel presenter 121–128, limite e retention separati|PARTIAL|M6|
|14 rinomina esterna + completamento locale, conflitto senza data, nessuna modifica|Swift isolato|merge bidirezionale, conflitto, noChange|3 precondizioni SIMULATED|PASS|M1 con adapter|
|14 errore update poi assenza, export a sessione aperta, Retry|STATIC|due assenze valide, invio spontaneo e recupero|DATA-001, BUG-001/002. Probe nativo non eseguito|PARTIAL|M1–M2|
|15 A visibile, Settings aperte, clic B|Swift isolato|showSecondary(B)|comandi vuoti, resta A. Dopo chiusura nuovo clic funziona SIMULATED|FAIL|M5|
|15 pausa, esclusione, ultima attività completata|STATIC|selezione idonea|guard e cancellazione timer presenti, durata reale ignota|PARTIAL|M5|
|16–17 righello, tema durante editing, VoiceOver|STATIC|mantiene focus e valori|quantizzazione e metodi accessibili presenti. Nessuna osservazione visiva|BLOCKED|M7|
|18 Quit durante scrittura fallita|STATIC|uscita sospesa|esito parziale DATA-002|PARTIAL|M3|
|18–19 Login, uninstall, update firmato e rollback|STATIC|rispetto conferme e integrità|controlli in UpdateSecurity 32–78, nessuna sostituzione tentata|BLOCKED|M7|
|13 storico sintetico e testo Unicode multilinea|Python SQLite|riapertura dopo rollback conserva testo|0/100/10000 righe, confronto esatto di 10000 titoli SIMULATED|PASS|M8 con GRDB|
|Tutte, uso prolungato, energia, memoria, frame|Instruments assente|nessuna crescita anomala|nessuna misura|NOT TESTED|M8|

## Sessioni ricostruite

- Mattina, DB vuoto. Entrata breve annullata, poi apertura intenzionale. Incollare immagine e testo, Invio, digitare ancora e cambiare app. La seconda cattura dipende dalla riabilitazione del composer. Il debounce lascia una finestra prima della persistenza in caso di arresto brusco. Distinguere da chiusura ordinata con flush.
- Pianificazione. Creare A e B, modificare subito A, spostare la nota, cambiare effort, spuntare uno Step, passare a B mentre il titolo Step è in modifica. Il dettaglio usa identità per task. Verificare che un titolo in sospeso non migri su B. Il testo di New step prima di Invio è stato della vista, senza promessa di persistenza.
- Interruzione. Trascinare B mentre arriva un completamento esterno, uscire e rientrare dal ponte. La convalida intercetta un insieme diverso di ID, non garantisce il risultato di due riordini concorrenti sullo stesso insieme. Verifica aperta. Su banner durante Settings vedere BUG-003.
- Sera. Completare l'ultimo task, controllare più volte i cinque recenti, riaprire. Nessun comando di ripristino previsto. Eliminare soltanto fixture, verificare la sesta espulsione e la sopravvivenza delle note inbox. Chiudere con edit pendente e simulare fallimento prima di ripetere l'operazione.
