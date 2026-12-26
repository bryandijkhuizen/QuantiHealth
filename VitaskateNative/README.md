# Vitaskate testen op het ijs en op de weg

Deze handleiding hoort bij hoofdstuk 11 van [REQUIREMENTS.md](Design/REQUIREMENTS.md). Alles wat tot nu toe is nagekeken, is nagekeken met nagemaakte sessies en in de simulator. Wat hieronder staat kan alleen met een echte iPhone en Apple Watch.

## 1. De app op je toestellen zetten

1. Open `VitaskateNative.xcodeproj` in Xcode. Bestaat het nog niet of is `project.yml` gewijzigd, maak het dan opnieuw:

```bash
xcodegen generate
```

2. Kies bij beide onderdelen (Vitaskate en VitaskateWatch) onder Signing & Capabilities je eigen team. Dat staat nu leeg.
3. Zet de app op je iPhone. De Watch-app komt mee.
4. Open de app op beide toestellen en geef toestemming voor beweging, locatie en Apple Gezondheid.

Je hebt iOS 26 en watchOS 26 of nieuwer nodig.

## 2. Meetproef rondes

| Stap | Waar | Wat je doet |
|---|---|---|
| 1 | Hal | 3 sessies van 25 rondes. Watch om, iPhone in de achterzak. Start op de Watch |
| 2 | Hal | Leg per ronde de echte tijd vast: transponder, of film de finishlijn |
| 3 | Buitenbaan | 2 sessies van 25 rondes. Tik één keer op Lap als je over de lijn komt |
| 4 | Lang stuk | 2 tochten van minstens 10 km, waarvan één met een herhaald rondje |
| 5 | Hal | Lastige gevallen: pauze, handen los, handen op de rug, binnenbaan, drukke baan |

Schrijf per sessie op: datum, baan, lengte van de baan, Watch of iPhone, en wat je anders deed dan gewoon rijden.

## 3. De metingen van het toestel halen

Elke sessie staat als bestand met de naam `datum_tijd_bron_code.vslog` op het toestel. Een sessie van de Watch gaat vanzelf naar de iPhone zodra die in de buurt is.

- In de app: open de sessie en kies delen. Stuur het bestand met AirDrop naar je Mac.
- Of met de Mac: open Finder, kies je iPhone, ga naar Bestanden en sleep de map Vitaskate naar je Mac.

## 4. Vergelijken met de echte tijden

Zet de echte rondetijden in een tekstbestand, één per regel, in de volgorde waarin je ze reed. Schrijf ze als `38.21` of als `0:38,21`.

```bash
cd VitaskateKit && swift run meet analyse ../sessie.vslog --ref ../tijden.txt
```

Heb je geen tijden per ronde maar wel getikt op Lap bij elke doorkomst, gebruik dan je tikken als vergelijking:

```bash
cd VitaskateKit && swift run meet analyse ../sessie.vslog --tikken
```

Voor een lang stuk geef je de echte afstand op, bijvoorbeeld van een gemeten route:

```bash
cd VitaskateKit && swift run meet analyse ../tocht.vslog --km 12.0
```

De uitkomst zegt per sessie hoeveel rondes gemist of te veel geteld zijn, de afwijking per rondetijd, en of de norm gehaald is.

| Meting | Buiten | Hal |
|---|---|---|
| Juist aantal rondes | 99% | 98% |
| Afwijking per rondetijd, mediaan | 0,5 s of minder | 1,0 s of minder |
| Afwijking van de afstand op een lang stuk | 2% of minder | niet van toepassing |

Haalt de hal de norm niet, dan toont de app in de hal alleen het aantal rondes en de gemiddelde rondetijd.

Bekende grens uit de nagemaakte sessies: op een baan van 50 m telt de pols ongeveer 96% goed. De iPhone in de achterzak haalt daar wel 100%.

## 5. Apple Fitness en Gezondheid

Doe deze tests op echte toestellen. Kijk na elke test in de app Fitness, in Gezondheid, en in Vitaskate bij de sessie.

| Nr. | Test | Geslaagd als |
|---|---|---|
| T1 | Hal, 5 rondes | Eén training, binnen, juiste duur en afstand, geen kaart |
| T2 | Buitenbaan, 5 rondes | Kaart zichtbaar, afstand klopt met de rondes |
| T3 | Lang stuk van minstens 5 km | Complete route, afstand hooguit 2% ernaast |
| T4 | Sessie met pauze | De pauze telt niet mee in de trainingstijd |
| T5 | Watch zonder iPhone in de buurt | De training verschijnt later, één keer |
| T6 | App geforceerd gestopt tijdens de sessie | Herstel levert één training op |
| T7 | Opslaan mislukt en opnieuw geprobeerd | Eén training, één route |
| T8 | Ringen vóór en na de sessie | Energie en beweging tellen één keer |
| T9 | Quantivita | Zelfde tijd, afstand, hartslag en rondes |
| T10 | Training van de Watch vervangen vanaf de iPhone | Eén training, met hartslag, energie en route. Ringen gelijk |

Voor T7: zet het toestel vlak voor het stoppen op slot of trek de toestemming voor schrijven in bij Instellingen, stop de sessie, herstel de toestemming en kies daarna opnieuw opslaan.

T10 beslist of een correctie later ook de training in Apple Gezondheid mag vervangen. Tot die test slaagt, blijft een correctie alleen in Vitaskate.

### Wat al in de simulator is nagekeken

| Onderdeel | Uitkomst |
|---|---|
| Buitenbaan opslaan vanaf de iPhone | Eén training, 5 rondes, 2000 m, route met 278 punten |
| Hal opslaan vanaf de iPhone | Eén training, 5 rondes, geen route |
| Zonder Watch | Geen hartslag en geen energie, ook geen nul |
| Zelfde training nog eens schrijven met hoger versienummer | Blijft één training, mits route en hartslag opnieuw worden meegegeven |

### Invullen na de tests

We nemen niet aan dat Fitness alles toont.

| Gegeven | Opgeslagen in HealthKit | Zichtbaar in Fitness |
|---|---|---|
| Rondes | | |
| Tussentijden | | |
| Naam Vitaskate | | |
| IJs of skeeler | | |
| Afstand | | |
| Route | | |

## De schermen en de ontwerpen

De app gebruikt de schermen uit `Design/schermen`. Elk scherm is nagetekend in `VitaskateKit/Sources/Screens*` en wordt gevuld met echte gegevens in `App/iPhone/Builders.swift`.

Zelf vergelijken, vanuit de map `VitaskateKit`:

```bash
swift run render ../Design/schermen /tmp/vergelijk
```

```bash
swift run render ../Design/schermen /tmp/vergelijk-licht --licht
```

Per scherm komt er een afbeelding `<naam>-naast.png`: links het ontwerp, in het midden de app, rechts het verschil.

Controle van Apple Gezondheid (tests T1 tot en met T10): open een sessie en houd het scherm twee seconden ingedrukt. Je ziet dan wat er voor die sessie in Apple Gezondheid staat.

### Wat werkt en wat nog niet

Werkt in de app: welkom, de vier hoofdschermen met hun lege varianten, nieuwe sessie (rondjes en lang stuk), baan toevoegen, rijden (rondjes, lang stuk, zelf tellen, geen GPS), korte sessie, herstelde sessie, samenvatting van rondjes en tocht, rondes nakijken, niet in Gezondheid, instellingen, uitvoer als tabel, alles wissen. Op de Watch: start, ronde, ronde klaar, bediening, lang stuk, geen GPS, bewaard, wachten op iPhone.

Profiel en account (eisen hoofdstuk 14): het profiel werkt op het toestel. Inloggen met Apple en synchroniseren werken pas als de Quantivita-server met de routes uit `services/quantivita-mcp/server/src/vita-apps.js` is uitgerold en de app is gebouwd met de capability Sign in with Apple. Bij het testen wijst `-VitaskateAPIBaseURL http://localhost:<poort>` naar een eigen server.

Strava: de app toont de koppeling alleen als hij gebouwd is met de gegevens van een Strava-applicatie. Kopieer `Config/Secrets.example.xcconfig` naar `Config/Secrets.xcconfig` en vul ze in; de build op GitHub gebruikt de secrets `STRAVA_CLIENT_ID` en `STRAVA_CLIENT_SECRET`. Niet op echte toestellen geprobeerd: koppelen, en of Strava de rondes en de getekende baan in de hal toont.

Nog niet werkend, het scherm is er wel:

- Vaste afstand en intervallen (staan daarom niet in de keuzelijst).
- Schaatsen en onderhoud (leeg scherm).
- Delen als afbeelding (deelt nu tekst).
- "Zo schatten we je rondetijd" toont de voorbeeldtekst uit het ontwerp.
- Opnemen met de Watch vanaf de iPhone: de iPhone opent de Watch-app, maar dit is niet op echte toestellen geprobeerd.
- De opgeslagen plek van de rondelijn wordt nog niet gebruikt: je eerste tik bij de lijn zet hem.
- De kaart achter een tocht is de tekening uit het ontwerp, geen echte kaart.
- Records op het scherm Voortgang tonen alleen snelste ronde en langste tocht.

## TestFlight

Vitaskate volgt de release-flow van QuantiHealth (`docs/git-flow.md`). Een tag `vitaskate-native-ios-v<versie>` op `main` start `.github/workflows/testflight.yml`, die bouwt en uploadt.

Na het toevoegen of weghalen van bestanden het Xcode-project opnieuw maken, vanuit `VitaskateNative`:

```bash
xcodegen generate
```

De tests draaien:

```bash
bash ../scripts/test_vitaskate_native.sh
```

Build 1 en 2 van versie 0.2 zijn op 22 december 2026 met de hand geüpload vanaf een Mac, buiten deze flow om.

Let op bij het testen: de achtergrondmodus `workout-processing` bestaat niet voor de iPhone-app; App Store Connect weigert die waarde. Sinds build 2 blijft de iPhone-app daarom ook in de hal doorlopen via locatie, met een grove plek die verder niet wordt gebruikt. Controleer op een echte iPhone of een binnensessie doorloopt met het scherm vergrendeld. Staat locatie uit, dan stopt het tellen zodra het scherm uitgaat; de app meldt dat.
