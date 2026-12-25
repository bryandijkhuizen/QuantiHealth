# Bouw Quantivita voor Mac

Bouw de Mac-app van Quantivita: een persoonlijk trainingsdashboard met een pagina per sport. Ik ben de enige gebruiker. De app is om terug te kijken en te vergelijken, niet om workouts op te nemen.

Het ontwerp is af en staat als klikbaar prototype in `design/mac/`:

- `index.html`: opmaak, kleuren en maten
- `app.js`: schermen, grafieken, berekeningen en insights
- `data.js`: verzonnen voorbeelddata

Open `index.html` in een browser en bekijk elk scherm, ook met de knoppen boven het venster (workout, toestand, thema, breedte). Die balk en de Nederlandse toelichting eronder horen niet bij de app. Het prototype bepaalt hoe de app eruitziet en rekent. Neem de webcode zelf niet over en verpak hem niet in een webview.

## Stap 0: eerst kijken, dan een plan

Schrijf nog geen code. Zoek uit en leg kort vast:

1. Hoe de iPhone-app is opgebouwd en welke modellen, berekeningen en stijlonderdelen de Mac-app kan delen.
2. Wat de Watch-app en de server nu al doen, en welke gegevens de server al van de iPhone krijgt.
3. Welke velden uit het prototype nog ontbreken. Let op kilometertijden, route, hartslagverloop, rondetijden, vermogen en sets per oefening.
4. Hoe snel gegevens nu van Watch naar server gaan, en waar de vertraging zit.

Geef daarna een plan met de volgorde, de wijzigingen per onderdeel (Watch, iPhone, server, Mac) en je open vragen. **Wacht op mijn akkoord voordat je bouwt.**

Mijn voorkeur is een native SwiftUI-app als extra target in het bestaande project, met Swift Charts en MapKit. Zie je in de code een goede reden om het anders te doen, leg die dan voor.

## Zo realtime mogelijk

Dit is een harde eis. Nieuwe gegevens verschijnen vanzelf, zonder verversen of syncknop. De route is Apple Watch → iPhone → server → Mac. De Mac leest Apple Health niet zelf uit.

- **Tijdens een workout** die Quantivita op de Watch opneemt: stuur de waarden live door naar de Mac. Kijk naar het spiegelen van de workoutsessie van Watch naar iPhone en een open verbinding van server naar Mac.
- **Daarbuiten:** gebruik achtergrondlevering van HealthKit op de iPhone.
- Controleer in de actuele documentatie van Apple wat er op de achtergrond mag en hoe vaak. Meld per soort gegeven welke vertraging realistisch is, en beloof niet meer dan Apple toestaat.
- Een onderbroken verbinding herstelt vanzelf en haalt gemiste gegevens op. Dezelfde workout mag nooit dubbel verschijnen, ook niet als hij via zowel Apple Health als Strava binnenkomt.
- Vermogen van Zwift-ritten komt via Strava en niet via Apple Health. Voeg die gegevens samen met de bestaande workout.
- Progressa mag via een gewone sync binnenkomen.
- Bewaar gegevens lokaal op de Mac, zodat de app zonder verbinding meteen de laatste stand toont.

Syncstatus onderaan de zijbalk:

- "Live": alleen als er op dat moment echt gegevens binnenstromen
- "Updated 2 min ago"
- "iPhone not reachable · last data 14:32"

Een klik toont per bron (Apple Watch, iPhone, Strava, Progressa) wanneer er voor het laatst iets binnenkwam.

## Schermen

Venster standaard 1440 × 900, bruikbaar vanaf 1100 px breed. Zijbalk van 220 px. Een sport staat er alleen in als er workouts van zijn.

1. **Overview:** livekaart (alleen tijdens een workout), Today en This week, insights, een kaart per sport, trainingsuren per week, herstel, laatste vijf workouts
2. **Running**
3. **Cycling:** filter All, Outdoor, Indoor
4. **Strength**
5. **Skating:** filter All, Ice, Road
6. **Workout detail:** voorlopig alleen voor runs, met één cursor door tempo, hartslag, hoogte en kaart
7. **Plan**
8. **All workouts**

Heart, Sleep, Recovery, Body en Settings zijn nog niet ontworpen. Laat ze uit de zijbalk tot er een ontwerp is.

Periodekeuze (30 days, 90 days, This year, All time) en "Compare with previous period" staan op elke pagina, behalve Plan en Workout detail. Periode en filter gelden voor alles op de pagina, met één uitzondering: herstel, slaap, HRV en rusthartslag tonen altijd de laatste meting tegen mijn normale bereik van de afgelopen 60 dagen.

## Rekenregels

Zet berekeningen en insights in losse code zonder UI, met tests.

- **Vergelijken:** toon een verschil alleen als de vorige periode volledig is bijgehouden en minstens 4 workouts telt. Anders "Not enough data yet".
- **Gemiddeld tempo en snelheid:** totale tijd en totale afstand, niet het gemiddelde van losse gemiddelden. Gemiddelde hartslag weegt naar tijd en slaat workouts zonder hartslag over.
- **Trendlijn bij tempo:** alleen rustige duurlopen, vanaf 5 runs. Een rechte lijn bij 30 en 90 dagen, maandgemiddelden bij langere periodes.
- **Vermogen:** alleen ritten met een vermogensmeter. Zonder meter geen leeg veld. Hoogtemeters alleen bij buitenritten.
- **Geschat 1RM:** Epley, gewicht × (1 + herhalingen / 30), altijd met het label "Estimate". Herstel krijgt dat label ook.
- **Vergelijkbare runs:** zelfde type en maximaal 15% verschil in afstand.
- **Hartslagzones, herstel en normale bereiken:** gebruik wat Quantivita al heeft. De zones en waarden in het prototype zijn voorbeelden.
- **Weken** beginnen op maandag. Een week of maand die niet compleet is, krijgt een lichtere staaf met stippelrand.

**Insights:** neem de regels en drempels over uit `insights()` in `app.js`. Maximaal drie per pagina, belangrijkste eerst. Op Overview komt eerst de belangrijkste per sport. Elke insight noemt de periode en de getallen en linkt naar de grafiek. Zonder resultaat: "Nothing unusual this period." Beweer geen oorzaak, voorspel geen blessures en geef geen medisch advies.

**Grafieken:** nooit twee y-assen in één grafiek, geen vloeiende curves, gaten blijven open. Sneller staat hoger.

## Toestanden

- **Nieuwe workout:** verschijnt vanzelf en wordt kort gemarkeerd. De pagina verspringt niet en mijn scrollpositie blijft staan. De livekaart wordt op dezelfde plek een samenvatting.
- **Minder dan 4 workouts van een sport:** toon de losse sessies en leg uit wanneer trends beginnen.
- **Laden:** titel, zijbalk en periodekeuze staan er meteen.
- **Verbinding valt weg tijdens een workout:** laatste waarden blijven gedempt staan, met tijdstip.
- **iPhone geeft dagenlang niets door:** melding bovenaan, en in het weekrooster "No data yet" in plaats van "Missed".
- **Gemiste training:** alleen melden, niet verplaatsen.

## Stijl

Donker is de standaard, licht werkt overal. Neem de kleuren, maten en tekstgroottes over uit de CSS in `index.html`. De sportkleuren zijn definitief:

| Sport | Donker | Licht |
|---|---|---|
| Running | `#A99BFF` | `#6D4FE0` |
| Cycling | `#7FA32B` | `#3A5F0B` |
| Strength | `#FFC857` | `#B7791F` |
| Skating | `#C93FB0` | `#B0189A` |

- De hartslagkleur (`#FF8A8A` donker, `#B91C1C` licht) is alleen voor hartslag. Mint is alleen voor knoppen, links en actieve navigatie.
- Titels en cijfers in Space Grotesk 600 met cijfers van gelijke breedte, overige tekst in Inter.
- Kleur is nooit het enige verschil: gebruik ook vorm, label of arcering.
- Gebruik echte Mac-onderdelen waar het kan: vensterknoppen, menubalk, sneltoetsen, hover, toetsenbordbediening en VoiceOver-labels.
- Alle tekst in de app is Engels. Kilometers, kilo's en 24-uursnotatie.

## Volgorde

Bouw in deze stappen. Laat na elke stap zien wat werkt, met schermafbeeldingen naast het prototype, en wacht op mijn reactie.

1. Projectopzet, gedeelde modellen, stijl, rekenregels met tests. Overview en Running met voorbeelddata.
2. Echte gegevens van de server, lokale opslag en syncstatus.
3. Cycling, Strength, Skating, Workout detail, Plan en All workouts.
4. Live workouts van Watch tot Mac, inclusief wegvallende verbinding.
5. Alle toestanden, licht thema, 1100 px en toegankelijkheid nalopen.

## Klaar als

- De totalen op Overview gelijk zijn aan die op de sportpagina's.
- De tests voor rekenregels, insights en dubbele workouts slagen.
- Een workout op de Watch live op de Mac te volgen is. Meet de vertraging en meld die.
- Een afgeronde workout zonder handeling in de lijst verschijnt.
- De iPhone- en Watch-app blijven werken zoals nu.

## Grenzen

- Vraag het eerst als je de server uitrolt, een databaseschema wijzigt, gegevens verwijdert of een nieuwe afhankelijkheid toevoegt.
- Upload niets naar Strava.
- Zet geen sleutels, tokens of gezondheidsgegevens in de code, logs of commits. De verbinding met de server is versleuteld en vereist inloggen.
- Kun je iets niet testen zonder echte Watch of iPhone, zeg dat dan en geef me de stappen om het zelf te controleren.
