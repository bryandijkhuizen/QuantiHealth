Wijzigingen in Quantivita: Strava weg uit de gewone schermen, de log wordt een echt
activiteitenoverzicht, en een workout moet volledig te bewerken zijn.
(Dit vervangt deel A "Strava-upload verwijderen" uit de eerdere Watch-prompt: Strava blijft
alleen in het Merge Center.)

## Werkwijze
- Nieuwe branch: `feature/log-overview-edit-workout`.
- Begin met een korte inventarisatie en een testplan, en wacht op mijn akkoord.
- Liever een vraag vooraf dan een aanname. Meld pas "klaar" als alle tests aantoonbaar slagen.

## 1. Strava weg uit alle schermen behalve het Merge Center
Haal ALLE Strava-onderdelen weg van:
- Health › Log: de Strava-kaart ("625 ready to upload · 6 split runs to merge",
  "Nothing to upload", "Sync center"), de knoppen "Upload", de status "Not on Strava" en de
  tekst "An overlapping activity is already on Strava. Existing activities cannot receive…".
- Training › Log en Training › Today: de rij "Saved to Apple Health · Not on Strava · Upload"
  onder elke workout-kaart (Apple Health-status mag blijven als klein label).
- Workout detail: de knop "Upload to Strava" en de melding bovenaan
  "… exercises need a Strava name before sets can be included…".
- Overal: geen losse activiteiten meer naar Strava. Geen uploadknoppen, -statussen,
  -tellers of -queues buiten het Merge Center. Verwijder de bijbehorende code; geen dode code
  of uitgeschakelde flags.
Strava blijft ALLEEN bestaan in het Merge Center (zie punt 3).

## 2. Rode "Merge activities"-blok weg
- Verwijder de rode kaart "Your run was split in two … Merge activities" uit de log.
- Geen merge-suggesties of overlap-meldingen meer in de log zelf.

## 3. Merge Center (vervangt de Strava sync center)
- Eén scherm "Merge Center", bereikbaar via een merge-icoon rechtsboven in Health › Log en
  via You › Connections.
- Hier gebeurt al het samenvoegen: de lijst begint LEEG, ik voeg zelf activiteiten toe via
  "+ Add activity" (laatste 14 dagen, per dag gegroepeerd, zoeken en filteren op type), en
  elke toegevoegde activiteit kan ik verwijderen (× en swipe). Volgorde automatisch op
  starttijd; "Merge N activities" pas actief vanaf 2 geldige activiteiten (zelfde type, geen
  overlap; waarschuwing bij een gat > 2 uur). Vanuit een workout-detail staat alleen die
  workout erin (ook te verwijderen).
- Zoek uit waar de onbekende, vooraf ingevulde activiteiten vandaan kwamen (seed/demo-data,
  dubbele Health+Strava-records?) en ruim ze op; demo-data alleen in DEBUG-builds.
- Strava hoort alleen hier: de verbindingsstatus, Strava-activiteiten die je als bron kunt
  kiezen bij het samenvoegen, en (optioneel, achter een duidelijke knop) het resultaat van een
  merge naar Strava sturen. Individuele workouts uploaden kan hier ook NIET.
- Vraag mij in je plan of het naar Strava sturen van een merge-resultaat er nu al in moet of
  later; bouw het niet zonder akkoord.

## 4. Log = overzicht van ALLE activiteiten
Health › Log wordt één chronologisch overzicht van al mijn activiteiten:
- Bronnen: Quantivita/Progressa-workouts én alle workouts uit Apple Health/Fitness (wandelen,
  hardlopen, fietsen, kracht, enz., van elke app die naar Health schrijft).
- Geen dubbelingen: een Quantivita-workout die ook in Health staat (zelfde HKWorkout-UUID of
  external UUID, of zelfde tijdvak + type) verschijnt één keer, met beide bronnen als label.
- Per kaart: datum/tijd, bron-label(s), type, naam, en de 3 belangrijkste waarden per type
  (kracht: duur, oefeningen · sets, volume; cardio: afstand, duur, kcal).
- Gegroepeerd per week met weektotalen; filterchips bovenaan: All, Strength, Run, Walk,
  Ride, Other.
- Tik op een kaart → detail. Krachtworkouts naar het workout-detail (punt 5); run/ride/walk
  naar het nieuwe GPS-detail (zie 04-outdoor-gps.md); overige naar een eenvoudig detail.
- Pull-to-refresh haalt nieuwe Health-workouts op; geen losse sync-knop meer nodig.

## 5. Workout bewerken (vanuit Training)
- Training › Log en Training › Today: tik op een workout → workout-detail.
- In het detail rechtsboven een knop "Edit" (en onderaan bij de oefeningen "Edit exercises").
- In de bewerkmodus kan ik ALLES aanpassen:
  - workoutnaam, start- en eindtijd;
  - per set: kg, reps, RIR (direct in de rij, numeriek toetsenbord, komma én punt,
    −/+ boven het toetsenbord), set toevoegen, set verwijderen (swipe), warm-up aan/uit;
  - oefeningen toevoegen (zelfde Add exercise-scherm, één per keer), verwijderen en de
    volgorde wijzigen (slepen);
  - een oefening vervangen door een andere (sets blijven staan).
- Bovenaan in de bewerkmodus "Cancel" en "Save". Cancel gooit alle wijzigingen weg (met
  bevestiging als er iets veranderd is). Save slaat alles in één keer op.
- Na Save: volume, PR's en geschat 1RM worden opnieuw berekend; de wijzigingen gaan naar de
  backend/Progressa (zelfde workout-id, bijwerken en niet opnieuw aanmaken) en de metadata van
  de Quantivita-HKWorkout in Apple Health wordt bijgewerkt.
- Onderaan het detail alleen nog "Merge with previous or next activity" (opent het Merge
  Center met deze workout). GEEN "Upload to Strava".

## 6. Testen (verplicht)
In de repo:
- Unit: dedupe-logica voor de log; groeperen per week en filters; herberekening van
  volume/PR/1RM na bewerken; Cancel verandert niets; merge-validatie.
- Test/lint die faalt als er buiten het Merge Center nog Strava-upload-code of -UI bestaat.
- UI-test: Training › Log → workout openen → Edit → kg/reps/RIR van een set wijzigen, set
  toevoegen, set verwijderen, oefening toevoegen en verplaatsen → Save → detail en log tonen
  de nieuwe waarden; app herstarten → wijzigingen staan er nog.
- UI-test: Health › Log toont Quantivita-, Progressa- en Apple Health-activiteiten door
  elkaar, zonder dubbelingen en zonder Strava-elementen.
- UI-test Merge Center: leeg → 2 toevoegen → 1 verwijderen → knop uit → weer toevoegen → merge.
- Volledige testsuite groen (verwijderde Strava-tests netjes weg).
Handmatig: light/dark, iPhone SE en 16 Pro Max, grote Dynamic Type; na een bewerking staat
de workout in Progressa met de nieuwe sets.

## Rapportage
Per punt wat je hebt gedaan, wat je verwijderd hebt, de testresultaten (volledige suite) en
wat je bewust NIET hebt aangepakt.
