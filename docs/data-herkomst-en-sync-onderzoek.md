# Herkomst en synchroniteit van data in QuantiHealth

Onderzoek van 23 december 2026. Stand van de code: `origin/develop` op commit `75b1faf` (Quantivita iOS 2.10.0 met widgets gemerged, server/MCP 0.20.0, desktop 0.1.0). Het onderzoek zelf was alleen-lezen.

**Over deze versie.** Persoonlijke gezondheids- en trainingscijfers (scores, datums van activiteiten, afstanden, tempo's en aantallen uit het echte account) zijn uit deze gepubliceerde versie weggelaten. Waar een bevinding tegen de echte data is gecontroleerd staat dat erbij, zonder de waarden. De punten 1 en 2 van het verbeterplan zijn daarna uitgevoerd in Quantivita MCP 0.21.0 en Quantivita iOS 2.12.0.

**Afbakening.** Quantivita is de kern: iOS-app, widgets, watch, server/MCP en de desktop-webapp. Progressa, Vitaplate, Vitaskate en Vitaride zijn meegenomen voor zover ze data aanleveren of delen. Vitaride is alleen gelezen, niet gestart.

**Hoe zeker is elk punt.** Achter elke bevinding staat een label:

- **[live]**: gecontroleerd tegen de echte server via de alleen-lezen MCP-tools en de Strava-connector.
- **[code]**: volgt rechtstreeks uit de code, niet op een toestel gezien.
- **[aannemelijk]**: de code maakt het mogelijk; of en hoe vaak het gebeurt moet op een toestel blijken.

---

## 1. Belangrijkste conclusies

1. **De server heeft geen betrouwbare daggeschiedenis.** De iPhone stuurt per sync één dag-rij ("nu") en alleen als de app open is. Dagen waarop de app niet geopend werd bestaan niet op de server: in een gecontroleerde periode van drie maanden had minder dan de helft van de dagen een rij. Alles wat de MCP en de webapp over trends zeggen, rust op die gaten. [live]
2. **De dagsleutel van die rij is de UTC-datum, niet jouw dag.** Tussen middernacht en 01:00 (winter) of 02:00 (zomer) schrijft een sync de nieuwe, bijna lege dag over de rij van gisteren heen. [code]
3. **Dezelfde score heeft meerdere waarden.** Herstel op de server is tot 19 december berekend met een oude formule en staat daardoor vrijwel vlak; de app rekent de geschiedenis op het toestel opnieuw uit en toont iets anders. Inspanning (strain) wordt door de server opnieuw berekend met een eigen formule. Body Battery en stress bestaan alleen op de telefoon. [live + code]
4. **Er zit niet-echte data in je account.** Een verzonnen demo-hardloopsessie (`seed-run`) staat in de echte data, en korte testritten uit Vitaride tellen mee als ritten in de weekvoortgang. [live]
5. **De weekvoortgang telt verkeerd.** Een workout waar een Progressa-log aan hangt wordt altijd als kracht geteld. In een gecontroleerde week is daardoor een lange indoor-rit als krachttraining geteld en ontbrak hij bij de fietsminuten, die zo ongeveer de helft te laag uitkwamen. [live]
6. **Niemand ziet hoe oud de data is.** De webapp, de widgets en de meeste MCP-tools tonen geen tijdstip van de laatste sync. De webapp toont de laatste rij als "nu", ook als die twee dagen oud is. [code]
7. **De app zelf ververst de dagcijfers niet bij terugkeer naar de voorgrond.** Stappen, slaap, herstel en Body Battery blijven staan zoals bij het opstarten, tot er een workout bij komt of je de workoutlijst omlaag trekt. De widget volgt de app en loopt dus mee achter. [code]

De rode draad: er is geen enkele plek waar "de waarde van dag X" definitief wordt vastgesteld. De telefoon, de server en de webapp rekenen elk hun eigen versie uit, met eigen daggrenzen.

---

## 2. Herkomst per gegeven

| Gegeven | Bron | Wie schrijft | Opslag | Wie leest |
|---|---|---|---|---|
| Stappen, actieve en rustenergie, afstand, trappen | Apple Health (iPhone + Watch, ontdubbeld door Health) | Health | toestel: dashboard-cache; server: dag-rij | app, widget (energie), webapp, MCP |
| HRV, rusthartslag, ademfrequentie, SpO2, temperatuur | Apple Health (Watch) | Health | server: dag-rij, als "laatste meting ooit" | app, webapp, MCP |
| Slaap (duur, fases) | Apple Health, alle bronnen samengevoegd | Health | server: alleen `sleepMinutes` in de dag-rij | app, webapp, MCP |
| VO2max | Apple Health | Health | server: rij op de meetdatum | app, webapp (grafiek), MCP |
| Gewicht, lengte, vetpercentage | Apple Health (weegschaal of ingetypt in Quantivita, dat schrijft naar Health) | Health / Quantivita | server: `daily[].bodyMassKg` + profiel | app, MCP (`get_profile`, `get_weight_history`), Vitaplate en Vitaskate via `/vita/profile` |
| Workouts | Apple Health: Apple Watch, Quantivita-watch-app, Strava (schrijft naar Health), Vitaskate, Progressa (alleen buitenopname) | de betreffende app | server: workout per HealthKit-UUID | app, webapp, MCP |
| Vermogen, cadans, streams van ritten en runs | Strava API (alleen lezen), opgehaald door de server | server | server: Strava-verrijking, één keer opgehaald | app, MCP (niet de webapp) |
| Krachtsets, oefeningen | Progressa (handmatig) | Progressa → Supabase/Postgres | gedeelde database; kopie als `progressaDetails` op de Health-workout | Progressa, Quantivita-app, MCP |
| Herstel, slaapscore | berekend op de iPhone | iPhone | server: dag-rij (alleen vandaag) | app, widget, watch, webapp, MCP |
| Body Battery, stress | berekend op de iPhone | iPhone | alleen toestel + App Group (widget) + watch | app, widget, watch |
| Inspanning (strain) | berekend op de iPhone én opnieuw op de server | beide | niet opgeslagen; server rekent bij elke leesactie | app (eigen waarde), MCP (serverwaarde) |
| Trainingsbelasting | iPhone (42/7 dagen, strain) én webapp (minuten, 7/28 rijen) | beide | nergens | app, webapp |
| Hartslagzones, max hartslag | iPhone: 220 min leeftijd; server: hoogste 15 s in een cardio-workout van het laatste jaar | beide | server-instellingen | app, MCP |
| Trainingsplannen | assistent via MCP, of de app | server (voorstel) → app accepteert | server: planbibliotheek; toestel: kopie | app, MCP |
| Voeding: plan en dagboek | Vitaplate (handmatig, barcode) | Vitaplate | toestel (SwiftData); server: plan en dagen | Vitaplate, MCP |
| Gegeten kcal in Health | Vitaplate schrijft naar Health | Vitaplate | Health → Quantivita dag-rij `dietaryEnergyKcal` | app, webapp |
| Schaatssessies | Vitaskate (sensoren iPhone/Watch) | Vitaskate | toestel, server (`<account>.vitaskate/`), Health-workout | Vitaskate; Quantivita alleen via Health |
| Fietsritten Vitaride | Vitaride (trainer) | Vitaride → Strava | eigen opslag + Strava | Quantivita via Strava → Health |
| Mindfulness, stemming | Quantivita (iPhone/Watch) | Quantivita → Health | Health + toestel | alleen de app |
| Widgetstand | momentopname van de app | iPhone-app | App Group `group.com.bryandijkh.quantivita`, één sleutel | widgets |

Kernverwijzingen: leeslijst HealthKit `QuantivitaNative/QuantivitaNative/Services/HealthKitService.swift:22-68`; dag-rij `Services/APIClient.swift:392-437`; widgetstand `ViewModels/AppModel.swift:1353-1365`; serveropslag `services/quantivita-mcp/server/src/server.js:1389-1428`.

Twee dingen die anders zijn dan je zou verwachten:

- **Vitaride schrijft niets naar Apple Health** (`savesRidesToHealth = false`, `Rouleur/App/Shared/Model/AppModel.swift:587-590`). De ritten komen in Quantivita doordat Strava ze in Health zet. Vitaride hangt niet aan het Vita-account. [code + live]
- **Progressa schrijft geen kracht-workout naar Health** en praat niet met de Quantivita-server. De server leest de Progressa-tabellen zelf en plakt de sets op de Health-workout met dezelfde starttijd (`progressa-reconcile.js:16-77`). [code]

---

## 3. Synchronisatie per route

| Route | Trigger | Venster | Bron van waarheid | Verwijderen/corrigeren |
|---|---|---|---|---|
| iPhone → server, volledige sync (`/ingest`) | app starten, inloggen, workoutlijst omlaag trekken, nieuwe workout terwijl de app open is, geforceerde sync | dag-rij: alleen vandaag; energie: 30 afgeronde dagen; VO2max: 30 dagen; gewicht: sinds laatste sync; workouts: 30 dagen (alles bij geforceerd) | telefoon; server voegt veld voor veld samen | niets wordt verwijderd; een 0 overschrijft wel een goede waarde |
| iPhone → server, workouts (`/healthkit/workouts`) | achtergrondmelding van Health, voorgrond, elke 30 min achtergrondtaak, ontgrendelen, einde watch-workout | wijzigingen sinds anker | Health | ja, verwijderde workouts komen door |
| Server → Strava | na elke sync, bij MCP-lezen hooguit elke 10 min | koppelen: start ±2 min; details één keer | Strava | nee: latere wijzigingen of verwijderingen op Strava komen niet door |
| Server → Progressa-database | als de Quantivita-app de Progressa-workouts opvraagt | laatste 50 logs | Progressa | bewerkingen komen door bij de volgende opvraag; oude kopieën worden nooit opgeruimd |
| Vitaplate → server | elke wijziging, app actief, live-event | per dag volledig vervangen, tot 300 dagen per sync | Vitaplate | ja, ook naar Health |
| Vitaskate → server | start, voorgrond, wijziging | per sessie | Vitaskate | server wel, Health niet |
| App → widget | als de app scores herberekent | momentopname | app | widget wordt leeg om middernacht |
| Server → webapp | één keer per pagina | hele document | server | geen verversing zolang de tab open staat |
| Plannen (MCP ↔ app) | MCP-aanroep; app stuurt hele bibliotheek | hele bibliotheek | server bij conflict | revisiecontrole per plan |

Zonder toestemming of bij een vergrendelde telefoon geeft Health niets terug; de app maakt daar 0 van en stuurt die 0 mee (`HealthKitService.swift:483, 492`; `APIClient.swift:398-415`). Oudere app-versies wissen geen nieuwe velden, omdat de server per veld samenvoegt (`workout-docs.js:47-62`).

---

## 4. Bevindingen

### A. Dagcijfers

**A1. Dagen zonder geopende app bestaan niet op de server.** [live] De dag-rij wordt alleen bij een sync op de voorgrond gestuurd en alleen voor "vandaag" (`AppModel.swift:1293-1304`, `APIClient.swift:397-415`). Alleen energie wordt voor de 30 voorgaande dagen aangevuld (`HealthKitService.swift:396-413`). Live: slaap en herstel hebben in de gecontroleerde maanden voor een minderheid van de dagen een rij, en ook recent ontbreekt een enkele dag volledig. Apple Health heeft die data wel. Een weekgemiddelde uit `get_metric_history` is dus soms het gemiddelde van één dag.

**A2. De waarde van een dag is "de stand op het moment van de laatste sync".** [code] Stappen en energie van een dag blijven staan op wat de laatste sync die dag zag; een sync om 14:00 betekent stappen tot 14:00 (energie wordt later wel gecorrigeerd). HRV en rusthartslag zijn de laatste meting ooit, zonder datumfilter (`HealthKitService.swift:192-200, 488-496`): draag je het horloge een paar dagen niet, dan gaat de oude waarde elke dag opnieuw als die van vandaag naar de server.

**A3. De dagsleutel is UTC.** [code] `Date.now.formatted(.iso8601…)` (`APIClient.swift:397`, ook `424` en `477-479`) geeft de GMT-datum. De aangevulde energierijen gebruiken wel de lokale datum (`HealthKitService.swift:420-424`). Een sync tussen 00:00 en 01:00/02:00 schrijft de nieuwe dag over de rij van gisteren. Dit heb ik niet in de live data kunnen aanwijzen; het vraagt een sync in dat uur.

**A4. De samenvatting in de app heeft geen datum.** [code] Bij terugkeer naar de voorgrond wordt alleen de workout-sync gestart (`App/QuantivitaNativeApp.swift:51-56`). Blijft de app over middernacht in het geheugen, dan toont hij gisteren als vandaag, en een sync via een zijroute (`AppModel.swift:539, 683, 1274`) stuurt de cijfers van gisteren onder de datum van vandaag.

**A5. Ontbrekend wordt 0.** [code] Alle velden van de samenvatting beginnen op 0 (`Models/HealthModels.swift:5-24`) en gaan als getal naar de server. De webapp toont dan "0,0 °C" polstemperatuur en een energiebalans van min je hele verbruik, en middelt de nullen mee (`apps/quantivita-desktop/src/lib/health.ts:76-85`). De iPhone verbergt ze zelf wel.

**A6. Slaap van vandaag kan een dutje of de nacht ervoor zijn.** [code] De samenvatting neemt de meest recente sessie sinds gisteren 00:00 (`HealthKitService.swift:201, 639-673`); het slaapscherm neemt de langste sessie per nacht (`Models/SleepMath.swift:79`). Die twee kunnen verschillen, en de eerste gaat naar de server.

**A7. Dagen zonder workout hebben geen inspanningswaarde.** [live] De server berekent strain alleen voor dagen met een workout (`server.js:4515-4533`); een recente rustdag ontbreekt dan ook. Het gemiddelde over een periode slaat rustdagen dus over en valt te hoog uit.

### B. Scores

**B1. Herstelgeschiedenis op de server is met twee formules berekend.** [live + code] Tot commit `2667cb9` (19 december, "real baselines") had herstel geen echte basislijn, waardoor HRV en rusthartslag constant 50 bijdroegen. Live staat herstel tot die datum vrijwel elke dag binnen een band van twee punten, ook op dagen waarop HRV sterk verschilde; daarna varieert het duidelijk. De server bewaart wat ooit is gestuurd en rekent niets opnieuw. De app bouwt zijn eigen 14- en 30-dagengrafiek op het toestel opnieuw op (`Scoring/BaselineEngine.swift:143-161`), dus app en MCP/webapp tonen voor dezelfde dag een ander herstel.

**B2. Vandaag heeft in de app zelf twee herstelwaarden.** [code] De tegel gebruikt de volledige berekening; de grafieken gebruiken daggemiddelden zonder slaapfases en temperatuur (`BaselineEngine.swift:149-158`).

**B3. Inspanning is op de server een ander getal.** [code] De server overschrijft bij het lezen de waarde met een eigen berekening op basis van alleen de Health-hartslag (`server.js:4535-4585`) en telt daarbij dubbele kopieën van dezelfde workout mee (zie C1). De app toont zijn eigen waarde op een schaal tot 21; de MCP geeft een percentage.

**B4. Body Battery en stress staan nergens op de server.** [code] De widget, de watch en de app tonen ze; een assistent of de webapp kan ze niet zien en dus ook niet uitleggen. Zonder telefoonwaarde rekent de server een eigen Body Battery uit met een andere formule (`server.js:3936-3999`).

**B5. De hartslagcache van vandaag wordt nooit ververst.** [code] `HeartMetricsService.swift:82` geeft de dag uit het geheugen terug; de enige plek die hem leegt (`:207`) wordt nergens aangeroepen. Stress, en daarmee Body Battery en de widget, rekenen de rest van de dag met de eerste lezing. Als die eerste lezing leeg was (telefoon vergrendeld), blijft hij leeg.

**B6. Trainingsbelasting en hartslagzones bestaan elk in drie varianten.** [code] App: strain met 42/7 dagen (`Models/TrainingLoadMath.swift:84-105`); webapp: minuten met 7/28 rijen (`apps/quantivita-desktop/src/pages/Recovery.tsx:56-70`). Zones: 220 min leeftijd in de app, waargenomen maximum op de server, Strava's eigen zones in de verrijking.

### C. Workouts

**C1. Ontdubbelen gebeurt op twee niveaus en niet overal.** [live + code] Opgeslagen staan onder meer: twee ritten met dezelfde starttijd (één met Strava-gegevens, één zonder), twee overlappende wandelingen met verschillende energiewaarden, en drie identieke ritten op één dag. `get_workouts` en de weekvoortgang klappen die samen (start binnen 3 minuten, `week-progress.js:65-88`). De REST-routes voor de app en webapp, de dagdocumenten, `/summary` en de strainberekening doen dat niet (`server.js:3043-3064, 3783-3803, 4520-4522, 4988-4995`). Een assistent ziet dus één workout in de lijst en een dubbele belasting in de dagcijfers.

**C2. Een Progressa-log maakt van elke workout een krachttraining.** [live] `typeOf` geeft type 5 terug zodra er `progressaDetails` aan hangt (`week-progress.js:36-39`). Live: een indoor-rit en twee wandelingen hebben een leeg Progressa-log (1 set, 0 kg). Gevolg in die week: twee keer zoveel krachtsessies gemeld als er aan de regel voldoen, en ongeveer de helft van de werkelijke fietsminuten. Waarschijnlijke oorzaak van die lege logs: Progressa's "importeer uit Health" maakt een workout-rij aan voor een cardio-activiteit (`ProgressaNative/.../HealthMetadataService.swift:47-61`).

**C3. Testritten vervuilen de data.** [live] Een reeks zeer korte Vitaride-ritten staat op Strava; ze komen via Health in Quantivita en tellen in de lopende week mee als ritten en minuten. Eerdere testritten staan niet meer op Strava maar nog wel in Quantivita: een verwijdering op Strava komt niet door. Enkele van deze ritten hebben een hartslag die geen echte inspanning kan zijn. Wie deze ritten reed is van buitenaf niet te zien.

**C4. Demo-data in het echte account.** [live] Als het accountbestand niet gelezen kan worden, geeft de server 14 verzonnen dagen en een verzonnen run terug (`server.js:4503-4513, 5244-5279`), en de eerste sync voegt daar de echte data in. `workout:seed-run` is op te vragen via de MCP. De bijbehorende verzonnen dag-rijen staan er vermoedelijk ook nog, voor zover de app die dagen niet heeft overschreven.

**C5. Tempo is berekend over verstreken tijd, inclusief pauzes.** [live] Bij een lange duurloop met pauzes geeft Quantivita een merkbaar lagere snelheid dan Strava, dat met bewegende tijd rekent. Het veld heet `distance-over-duration`. Daarnaast staan in één workout twee licht verschillende waarden voor gemiddeld vermogen (bovenin uit Strava, onder `running` uit Health).

**C6. Het opvragen van Progressa-workouts verwijdert data.** [code] De leesroute schrijft terug: alle opgeslagen Progressa-workouts worden weggehaald en alleen logs die op een Health-workout passen komen terug (`server.js:4854-4879`, `progressa-reconcile.js:69-77`). Een krachtlog zonder Health-workout (start meer dan 5 seconden verschil, of nog niet gesynct) verdwijnt stil uit Quantivita en de MCP.

**C7. Strava-koppeling: eenmaal "geen match" blijft zo, en details worden nooit ververst.** [code] `server.js:1245-1249, 1279, 1619`. Een workout die werd gecontroleerd voordat Strava hem had, krijgt nooit vermogen of cadans.

**C8. Een verwijderde watch-workout komt terug.** [code] De lijst "recente watch-workouts" (48 uur) wordt altijd weer ingevoegd en meegestuurd (`AppModel.swift:378`, `HealthWorkoutSync.swift:318-327`).

**C9. Lange workouts: zones tellen te weinig.** [code] Reeksen worden teruggebracht tot 240 punten (`HealthKitService.swift:813-816`); minuten per zone worden over die punten opgeteld.

### D. Tijd en daggrenzen

**D1. De server deelt workouts in op UTC-dag, behalve in de weekvoortgang.** [live + code] De functie `localDate` is in werkelijkheid UTC (`server.js:5205-5210`). De weekvoortgang gebruikt vast `Europe/Amsterdam` en een vaste startdatum 9 november (`week-progress.js:5-6`). Live zichtbaar bij plannen: een sessie die op een bepaalde dag gepland is, heeft in `list_plans` de datum van de dag ervoor (`training-plans.js:728`) en staat in de weekvoortgang wel op de juiste dag.

**D2. "Vandaag" is voor de MCP en de webapp de UTC-dag.** [code] `metric-history.js:33, 69`, `nutrition.js:207`, `apps/quantivita-desktop/src/lib/dateRange.ts:18-30`. Kort na middernacht valt je lokale dag buiten het standaardbereik.

**D3. Reizen.** [code] Nergens wordt per dag een tijdzone bewaard. Vitaplate rekent na een reis naar het westen de hele geschiedenis een dag terug en stuurt alles opnieuw (`VitaplateNative/.../LogEntry.swift:37`).

### E. Versheid en weergave

**E1. Geen tijdstip van laatste sync.** [code] De server kent `lastHealthSyncAt` en geeft het alleen via `/healthkit/sync-status`. `get_workouts`, `get_metric_history`, `get_profile` en `get_week_progress` geven het niet mee; dag-rijen hebben geen ontvangsttijd. De webapp toont het nergens (`apps/quantivita-desktop/src/lib/api.ts:76`).

**E2. Widget.** [code] Toont de laatste momentopname van de app zonder "bijgewerkt om" (`QuantivitaLiveActivity/VitalsWidgets.swift:36-50`). Er is geen achtergrondverversing: als je de app 's ochtends opent, staat die stand er 's avonds nog. Na middernacht blijft de widget leeg tot de app nieuwe waarden berekent. De watch-complicatie heeft geen datumcontrole en toont de laatste waarde onbeperkt; de watch krijgt ook scores die de telefoon zelf als "geen data" verbergt (`AppModel.swift:1337-1347`).

**E3. Webapp.** [code] Bouwt het overzicht zelf na in plaats van `/api/me/overview` te gebruiken; toont kilometertijden leeg omdat de vorm niet klopt (`types.ts:107-112` tegenover `HealthModels.swift:245`); toont geen van de nieuwe hardloop- en zwemmetingen uit 2.10.0 en zegt erbij dat ze niet gesynct zijn (`WorkoutDetail.tsx:280-285`); VO2max- en max-hartslagtegels zijn bijna altijd leeg; kan "6u 60m" en "5:60/km" tonen.

### F. Profiel en gewicht

**F1. Vijf plekken, geen bron van waarheid.** [code] Apple Health, Quantivita-server, het gedeelde Vita-profiel, Progressa (`profiles`, `measurements`) en Vitaride lokaal. Quantivita → Vitaplate/Vitaskate werkt. Andersom niet: een gewicht dat je in Vitaplate of Vitaskate typt komt nooit in Quantivita, de MCP of Health. Progressa-metingen zijn voor alle andere apps onzichtbaar. Vitaskate laat een getypt gewicht nooit overschrijven; Vitaplate wel, dus die twee kunnen verschillen.

**F2. Geboortedatum en geslacht die je in Quantivita typt, worden bij de volgende verversing overschreven** door wat Health teruggeeft, of door 0 (`AppModel.swift:375, 524-532`). Live is dat op de server terug te zien als een leeg profielveld.

**F3. Gewicht: verwijderen of terugdateren in Health komt niet door.** [code] Alleen metingen na de laatst gesynchroniseerde datum gaan mee (`AppModel.swift:1297-1310`). De live gewichtsreeks en het profiel kloppen onderling wel. [live]

### G. Voeding

**G1. Twee losse cijfers voor "gegeten".** [code] Het Vitaplate-dagboek (`get_food_log`) en `dietaryEnergyKcal` uit Health via Quantivita. Het tweede bevat ook andere apps en loopt achter tot Quantivita synct.

**G2. Het voedingsdagboek op de server is leeg.** [live] Vitaplate is gekoppeld en heeft een plan geüpload, maar `get_food_log` geeft geen enkele dag terug. Of dat komt doordat er niets is gelogd of doordat het uploaden niet werkt, kan ik van buitenaf niet zien.

### H. Opslag en robuustheid

**H1. Het hoofdbestand en `accounts.json` worden niet atomair geschreven** (`server.js:4610, 4955`); een crash halverwege leidt tot C4 of tot verlies van alle accounts en tokens. [aannemelijk]
**H2. De Postgres-opslag houdt het hele document zonder verlooptijd in het geheugen** (`postgres-store.js:229-243`); wijzigingen van buiten dit proces worden niet gezien. [aannemelijk]
**H3. Progressa heeft geen wachtrij voor offline invoer**: een set zonder verbinding is weg (`ProgressaModel.swift:702-713`). [code]
**H4. Vitaskate: een verwijderde sessie blijft als workout in Health en Quantivita staan**; ronde-correcties bereiken Health niet. [code]

---

## 5. Verbeterplan

Geordend op belang. Omvang: klein = tot een dag, middel = enkele dagen, groot = een week of meer.

| # | Probleem | Gevolg voor jou | Oplossing | Omvang | Risico |
|---|---|---|---|---|---|
| 1 | Serverfouten die nu verkeerde antwoorden geven (C2, C4, C6, D1, H1) | Weekvoortgang klopt niet, verzonnen run in de data, plannen een dag te vroeg, krachtlogs verdwijnen | Eén serverrelease: type niet meer afleiden uit een Progressa-log; minimumduur voor ritten; geen demo-data meer teruggeven en bestaande `seed-*` opruimen; plandata en dagindeling in de tijdzone van het account; leesroute Progressa schrijft niet meer weg; atomair schrijven | klein tot middel | laag; goed te testen met bestaande tests |
| 2 | Dag-rijen zijn momentopnamen met gaten en UTC-sleutel (A1 t/m A6) | Trends, gemiddelden en alles wat de assistent over herstel en slaap zegt rust op onvolledige data | De iPhone stuurt bij elke sync de laatste 30 dagen als dagtotalen uit Health (daggemiddelde HRV en rusthartslag, hoofdslaap per nacht, stappen, energie), met lokale datum, tijdzone en "ontbreekt" in plaats van 0. De samenvatting krijgt een datum. Eenmalig de geschiedenis opnieuw sturen | middel tot groot | middel: bestaande rijen worden vervangen; eerst naast elkaar draaien en vergelijken |
| 3 | Geen versheid zichtbaar (E1, E2) | Je weet niet of een cijfer van nu of van eergisteren is | `lastHealthSyncAt` en ontvangsttijd per dag in elke MCP-tool en in de webapp; "bijgewerkt om" op de widget; datumcontrole op de watch-complicatie | klein | laag |
| 4 | App ververst niet op de voorgrond; hartslagcache bevriest; fouten worden nullen (A4, B5, A5) | App en widget lopen achter; stress en Body Battery kloppen later op de dag niet | Bij voorgrond en dagwissel de samenvatting herladen; hartslagcache na enkele minuten ongeldig; mislukte lezing bewaart de vorige waarde en synct niet | klein tot middel | laag tot middel (meer Health-leesacties; batterij in de gaten houden) |
| 5 | Scores hebben meerdere waarden (B1 t/m B4, B6) | Herstel in de app wijkt af van MCP en webapp; Body Battery en stress onzichtbaar buiten de telefoon | De telefoon is de enige rekenaar: Body Battery, stress, strain en herstel per dag uploaden met een formuleversie; de server rekent strain niet meer zelf; geschiedenis eenmalig opnieuw berekenen en sturen na punt 2 | middel | middel: historische waarden veranderen zichtbaar |
| 6 | Ontdubbelen niet overal (C1) en testritten (C3) | Dubbele belasting in dagcijfers; testritten in je statistiek | Eén ontdubbelstap op de server vóór alle leesroutes en berekeningen; workouts kunnen markeren als "telt niet mee"; bestaande testritten opruimen (in Strava en Health moet je dat zelf doen) | middel | middel: totalen uit het verleden veranderen |
| 7 | Webapp rekent zelf en mist velden (E3, D2) | Andere getallen dan op de iPhone, lege kolommen | Webapp op de serveroverzichten en lokale dagen; kilometertijden en 2.10.0-metingen tonen; nullen als ontbrekend | middel | laag |
| 8 | Tempo over verstreken tijd; twee vermogens (C5) | Tempo wijkt af van Strava | Bewegende tijd gebruiken waar pauzes bekend zijn en het veld zo noemen; één leidende waarde per meting | klein | laag |
| 9 | Profiel en gewicht verspreid (F1 t/m F3) | Verschillend gewicht per app | Apple Health als bron voor gewicht; Vita-apps schrijven een getypt gewicht naar Health; Progressa leest het gedeelde profiel; getypte geboortedatum niet overschrijven | middel | middel: raakt vier apps |
| 10 | Strava bevroren, watch-workout komt terug, Vitaskate-verwijderingen, Progressa offline (C7, C8, H3, H4) | Losse randgevallen | Per stuk oplossen | elk klein | laag |

### Wat ik als eerste zou doen

**Eerst punt 1, daarna punt 2.**

Punt 1 is klein, raakt alleen de server en herstelt dingen die vandaag aantoonbaar fout zijn in wat de assistent en de weekkalender tonen. Het is ook de enige stap waarbij je zonder nieuwe app-versie resultaat ziet.

Punt 2 is de eigenlijke oorzaak achter het grootste deel van de rest. Zolang de dag-rij een momentopname met gaten is, bouwen de punten 3, 5 en 7 op los zand: versheid tonen heeft weinig zin als de helft van de dagen ontbreekt, en scores opnieuw berekenen kan pas als de invoer per dag vaststaat. Punt 3 kan klein en parallel, omdat het alleen iets toevoegt.

**Besluit (23 december 2026): vervangen.** Bestaande dagwaarden op de server mogen worden vervangen door opnieuw uit Health berekende waarden; historische cijfers mogen daardoor verschuiven. Alleen gaten vullen is afgevallen.

---

## 6. Wat ik niet kon nagaan

- Gedrag op een echt toestel of horloge: of de UTC-overschrijving (A3) in jouw gebruik voorkomt, hoe vaak Health leeg teruggeeft bij vergrendeling, hoe snel achtergrondmeldingen komen, wat de widget in de praktijk toont.
- Of productie op Postgres of op bestanden draait; de documentatie zegt Postgres sinds 20 december, de code-standaard is bestanden.
- De inhoud van de serveropslag buiten wat de MCP-tools teruggeven; de REST-routes van de app en webapp heb ik niet aangeroepen (geen sessie).
- Of het lege voedingsdagboek (G2) een fout is.
- Wie de korte Vitaride-testritten heeft gereden.
- Progressa's databasefunctie `progress_index` en de Vitaskate-watchcode zijn niet gelezen.
