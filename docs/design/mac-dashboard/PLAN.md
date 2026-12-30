# Quantivita voor Mac: bevindingen en bouwplan (stap 0)

> 30 december 2026: de pagina's Plan en Strength zijn vervallen; training zit in Progressa (`docs/progressa-integration.md` §11).

Stand: 24 december 2026. Er is nog niets gebouwd. Dit hoort bij `BUILD_PROMPT.md` en het prototype in `prototype/`.

Het onderzoek is gedaan door de code te lezen. Er is niets gecompileerd voor macOS en niets gemeten op een toestel. De lokale `develop` liep 41 commits achter op `origin/develop`; waar dat verschil maakt (dagrijen, serverversie 0.21.1) volgt dit document `origin/develop`.

## 1. Wat er al is

### iPhone-app
- Eén handmatig onderhouden Xcode-project met zes targets, iOS 26 en watchOS 10. Geen packages of externe afhankelijkheden. `Scripts/generate_project.rb` is verouderd en mag niet gedraaid worden.
- Herbruikbaar op de Mac zonder aanpassing (alleen Foundation of SwiftUI): `Models/`, `Scoring/` (`BaselineEngine` met 60 dagen, herstel, strain), en de rekenbestanden `OutdoorActivityMetrics` (tempo, snelheid, hartslagzones), `StrengthProgressMath` (Epley), `PerformanceMath`, `TrainingLoadMath`, `LogOverview.groupByWeek`, `WorkoutSeriesMath`.
- Stijl: `RDTheme.swift` heeft één UIKit-afhankelijkheid (adaptieve kleuren). Space Grotesk zit in de assets. Inter zit niet in Quantivita, wel in Vitaplate en Vitaskate.
- Niet bruikbaar op de Mac: `AppModel`, alles rond HealthKit, WatchConnectivity en Live Activities, en vrijwel alle schermen.
- De server-JSON van een workout past niet volledig in het bestaande `Workout`-model: series en kilometertijden staan plat in de JSON, het model verwacht ze genest. De Mac krijgt daarom een eigen leesmodel.

### Watch-app
- Neemt op met `HKWorkoutSession` en `HKLiveWorkoutBuilder`. Het startscherm biedt Strength en Run.
- Spiegelt de sessie naar de iPhone. De iPhone leest daaruit alleen hartslag en kcal.
- Waarschijnlijke bug: een run die op de Watch start, wordt op de iPhone gespiegeld als krachttraining binnen, en de lokale terugval neemt op zonder route.
- Schaatsen zit niet in Quantivita maar in de losse app Vitaskate.

### Server (0.21.1)
- Productie draait op Postgres met JSON-payloads, dus nieuwe velden vragen geen schemawijziging.
- `GET /health` geeft alles in één document van enkele MB. Er is geen wijzigingenlijst en geen detail per workout.
- Er bestaat al een open verbinding voor apps (`/vita/events`, SSE). Die meldt alleen profielwijzigingen, niet workouts, dagen, Strava, Progressa of plannen.
- Strava komt alleen binnen na een upload van de iPhone of een MCP-aanvraag. Er is geen webhook en geen timer. Automatisch koppelen gebeurt alleen voor runs.
- Dubbelen: `/health` voegt alleen exacte dubbelen samen. De ruimere regel (zelfde sport, start binnen 3 minuten) geldt alleen voor MCP. Een rit van Watch en Strava kan in `/health` dus twee keer staan.
- Inloggen: één synctoken per account, gebonden aan de iPhone. Een tweede toestel krijgt een 409.

## 2. Velden uit het prototype

| Onderdeel | Stand | Wat nodig is |
|---|---|---|
| Kilometertijden | Aanwezig | Nummer, tempo en hartslag per km afleiden |
| Hartslagverloop | Aanwezig, max. 240 punten | Niets |
| Tempoverloop | Aanwezig (`speedSamples`) | Niets |
| Route | Ontbreekt, bewust niet geüpload | iPhone uploadt routepunten |
| Hoogteverloop | Ontbreekt, alleen totaal | Meesturen met de route |
| Hartslagzones per workout | Alleen voor MCP berekend | Op de Mac berekenen met de zones van de server |
| Vermogen | Aanwezig als HealthKit het heeft | Zwift-vermogen uit Strava samenvoegen, ook de reeks |
| Binnen of buiten | Ontbreekt | iPhone stuurt het HealthKit-kenmerk mee |
| Sets per oefening | Aanwezig via Progressa | Niets |
| Schaatsen als sport | Ontbreekt (wordt "Workout") | Typecode toevoegen |
| Rondetijden, ijs of weg | Alleen in Vitaskate-sessies | Koppelen aan de workout |
| Soort run (easy, long, tempo) | Ontbreekt | Zie open vraag 3 |
| Beste tijden | Af te leiden uit kilometertijden | Niets |
| Herstel, slaap, HRV, rustpols | Dagrijen aanwezig | Normaal bereik op de Mac met `BaselineEngine` |
| Weekrooster gepland/gedaan/gemist | Aanwezig (`/training-progress`) | Niets |
| Doel, aftelling, fases | Ontbreekt | Zie open vraag 5 |
| Schaatsen in het plan | Geen plantype | Zie open vraag 5 |
| Syncstatus per bron | iPhone en Progressa aanwezig | Watch en Strava toevoegen |

## 3. Vertraging nu en haalbaar

| Gegeven | Nu | Haalbaar | Grens |
|---|---|---|---|
| Live tijdens een workout | Komt nooit bij de server | Enkele seconden, te meten op toestel | Alleen workouts die Quantivita op de Watch opneemt; iPhone moet bereikbaar zijn en internet hebben |
| Afgeronde workout, samenvatting | Seconden, als de iPhone bereikbaar is | Gelijk | Eén bericht van Watch naar iPhone plus één upload |
| Afgeronde workout, volledig | Na Health-sync van de Watch en een wake-up | Gelijk, meestal binnen minuten | Health is niet leesbaar bij een vergrendelde iPhone (zo staat het in de code; niet teruggevonden in Apples documentatie) |
| Stappen | Alleen als de app ververst | Hooguit één keer per uur | Apple begrenst stappen op de iPhone op elk uur |
| Energie, hartslag, HRV, rustpols, gewicht | Alleen als de app ververst | Zodra de iPhone ze heeft | Apple documenteert niet hoe snel de Watch buiten een workout doorgeeft; reken op minuten tot een uur |
| Slaap | Alleen als de app ververst | 's Ochtends, na de sync van de Watch | Zelfde |
| Zwift-rit via Strava | Pas bij een volgende upload of MCP-aanvraag | Kort na de upload naar Strava, met webhook | Afhankelijk van Strava |
| Progressa | Bij sync | Gelijk | Volgens de opdracht voldoende |

Uit Apples documentatie:
- Achtergrondlevering kent `immediate` en `hourly`. Sommige soorten zijn begrensd op elk uur; stappen op iOS is het genoemde voorbeeld.
- Wie de afhandeling drie keer niet afmeldt, krijgt geen achtergrondleveringen meer.
- Spiegelen (iOS 17, watchOS 10) start de iPhone-app op de achtergrond. Hoe lang die mag blijven draaien staat er niet; dat moet op een toestel blijken.
- HealthKit bestaat op macOS, maar lezen en schrijven werkt er niet. De route via de server is dus de enige.

## 4. Aanpak

**Mac-app.** Native SwiftUI met Swift Charts en MapKit, als nieuwe target `QuantivitaMac` in het bestaande project, macOS 26. Bestaande rekenbestanden en modellen krijgen lidmaatschap van de Mac-target; er wordt niets verplaatst, zodat de iPhone-app ongemoeid blijft. Nieuwe code (leesmodel, aggregaties, insights) komt in een map zonder UI met een eigen testtarget die op de Mac draait, zonder simulator. Lokale opslag als JSON-bestanden in Application Support, zoals de iPhone-app al doet. Geen nieuwe afhankelijkheden.

**Server**, alles toevoegend:
1. Inloggen voor de Mac met een eigen token dat alleen mag lezen.
2. Een leesroute voor het dashboard: workouts samengevoegd met de ruime dubbelenregel en met Strava-gegevens, plus alleen de wijzigingen sinds een tijdstip.
3. De bestaande open verbinding meldt voortaan ook workouts, dagrijen, plannen, Strava en Progressa. Na een onderbreking haalt de Mac de wijzigingen sinds het laatste tijdstip op.
4. Live: de iPhone stuurt waarden in, de server geeft ze door en bewaart ze niet.
5. Strava: webhook of timer, ritten automatisch koppelen, vermogensreeks samenvoegen.
6. Tijdstip van laatste ontvangst per bron.

**iPhone:**
1. Route, hoogteverloop, binnen/buiten en schaatsen als type meesturen.
2. Achtergrondlevering voor daggegevens, met upload van de dagrij van vandaag.
3. Tijdens een gespiegelde workout elke paar seconden de livewaarden naar de server.

**Watch:**
1. Afstand, tempo of snelheid, vermogen en cadans live uitlezen.
2. De bug met een run vanaf de Watch oplossen.

## 5. Volgorde

| Stap | Mac | iPhone en Watch | Server |
|---|---|---|---|
| 1 | Target, stijl, leesmodel, rekenregels en insights met tests; Overview en Running op voorbeelddata | Niets | Niets |
| 2 | Inloggen, echte gegevens, lokale opslag, syncstatus | Niets | Punten 1, 2, 3 en 6 |
| 3 | Cycling, Strength, Skating, Workout detail, Plan, All workouts | Route, hoogte, binnen/buiten, schaatstype | Punt 5, Vitaskate koppelen, plandoel |
| 4 | Livekaart, wegvallende verbinding | Live doorsturen, Watch-uitlezing, bugfix, achtergrondlevering | Punt 4 |
| 5 | Toestanden, licht thema, 1100 px, toegankelijkheid | Niets | Niets |

Na elke stap: schermafbeeldingen naast het prototype en wachten op akkoord. Elke serveruitrol wordt vooraf gevraagd; een uitrol zet ook de Progressa-API opnieuw neer.

## 6. Risico's

- **Achtergrondtijd van de iPhone tijdens een workout** is niet gedocumenteerd. Blijkt de iPhone te worden gepauzeerd, dan is live niet betrouwbaar haalbaar. Dit wordt in stap 4 als eerste op een toestel gemeten.
- **Testen zonder toestel:** live, achtergrondlevering en de Watch-bug zijn niet in de simulator te controleren. Daarvoor komen stappen die je zelf uitvoert.
- **Oude iPhone-builds** gebruiken dezelfde serverroutes. Alle wijzigingen zijn daarom toevoegend.
- **Eén serverproces** houdt accounts in geheugen. De open verbindingen vallen weg bij een herstart; de Mac moet dat opvangen.

## 7. Open vragen

1. **Inloggen op de Mac.** Voorstel: Sign in with Apple, waarna de server een token uitgeeft dat alleen mag lezen. Alternatief zonder serverwijziging: account-id en synctoken plakken, maar dat token mag ook schrijven.
2. **Routes naar de server.** De kaart vraagt GPS-punten op de server. Dat is tot nu toe bewust niet gedaan. Akkoord, eventueel met minder punten?
3. **Soort run.** De insights rekenen met "easy runs". Voorstel: het type uit de geplande sessie van die dag, en anders afleiden uit hartslagzones en afstand.
4. **Schaatsen.** Voorstel: sessies uit Vitaskate koppelen aan de workout voor rondetijden en ijs of weg. Live meekijken met schaatsen valt dan buiten deze versie.
5. **Doel en fases in het plan.** Voorstel: optionele velden op het plan (doel, datum, streeftijd, fases) en schaatsen als sessiesoort, eerst alleen in te stellen via Claude. De iPhone-app toont ze later.
6. **Strava.** Een webhook vraagt een eenmalige aanmelding bij Strava. Alternatief: elke 10 tot 15 minuten ophalen.
7. **Verspreiding.** Alleen lokaal draaien vanuit Xcode, of ook een ondertekende build met eigen versienummer en tag (`quantivita-mac-v…`)?
8. **Webdashboard.** `apps/quantivita-desktop` blijft bestaan en wordt niet aangeraakt. Klopt dat?
