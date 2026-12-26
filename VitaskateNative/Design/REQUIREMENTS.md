# Vitaskate: requirements

*a product by Quantivita*

| | |
|---|---|
| Versie | 0.2, concept |
| Datum | 22 december 2026 |
| Eigenaar | Bryan |
| Platform | iPhone, met een lichte Apple Watch-app |
| Ontwerp | map `schermen/` (PNG) en `prototype/` (klikbaar) |

**Leeswijzer.** Elke eis heeft een nummer en een prioriteit:

- **M**: moet in de eerste versie
- **D**: daarna
- **L**: later

Getallen met *(startwaarde)* zijn een voorstel en worden pas definitief na de test op het ijs (hoofdstuk 11).

---

## 1. Doel

Vitaskate neemt schaats- en skeelersessies op. Op een baan telt de app je rondjes vanzelf. Buiten legt hij een lang stuk van A naar B vast met GPS. Je hoeft tijdens het rijden niets aan te raken.

**De app is geslaagd als:**

1. je met één tik start en daarna niet meer naar je scherm hoeft;
2. het aantal rondes klopt, of met één tik te herstellen is;
3. ijs en skeeler in één overzicht staan;
4. elke sessie als training in Apple Gezondheid staat.

### Wat er al bestaat

| App | Wat hij doet | Wat Vitaskate anders doet |
|---|---|---|
| LAPP | Rondes tellen op ijs en skeelers op 400-meterbanen. Alleen iPhone. | Apple Watch, elke baanlengte, lange stukken buiten |
| Roll Pace | Skeelertochten met GPS en Watch, onderhoud van wielen | Rondjes, banen en ijs |
| Speed Skating App (Garmin) | Tijden van de MYLAPS-transponder op je horloge | Werkt op Apple Watch en zonder transponder |

Gebaseerd op de winkelpagina's, bekeken in december 2026. De apps zelf zijn niet getest.

---

## 2. Gebruikers en situaties

| Situatie | Wat iemand wil |
|---|---|
| Trainen in een hal | Rondetijden zien en vergelijken |
| Rijden op een buitenbaan | Hetzelfde, met GPS |
| Skeeleren van A naar B | Route, snelheid en tussentijden, geen rondjes |
| Een vast rondje buiten | Rondes van een eigen lengte |
| Natuurijs | Een baan zonder vaste lijn, of een tocht |

**Omstandigheden:** handschoenen, kou, snelheid, handen op de rug, weinig tijd om te kijken.

---

## 3. Ontwerpprincipes

1. **Eén groot getal per scherm.** Rondetijd op de baan, snelheid buiten.
2. **Voelen en horen gaat voor kijken.** Een tik op je pols en je tijd via je oortjes.
3. **Eerlijk over meten.** De app zegt erbij wat gemeten is en wat een schatting is.
4. **Nooit stilletjes wijzigen.** De app stelt een correctie voor, jij beslist.
5. **De Watch neemt alleen op.** Terugkijken en instellen doe je op de iPhone.

---

## 4. Functionele eisen

### 4.1 Sessie starten

| ID | Prio | Eis | Klaar als |
|---|---|---|---|
| ST-1 | M | Kiezen tussen ijs en skeeler. De app onthoudt de laatste keuze. | De keuze staat er nog na opnieuw openen. |
| ST-2 | M | Soorten sessie: rondjes op een baan, lang stuk. | Beide starten vanaf het scherm New session. |
| ST-3 | M | Skeeler staat standaard op lang stuk, ijs op rondjes. | Wisselen van sport past de standaard aan. |
| ST-4 | M | De app herkent een bewaarde baan aan je locatie en zet hem klaar. | Binnen 300 m *(startwaarde)* van een bewaarde baan staat die op het startscherm. |
| ST-5 | M | Kiezen of Apple Watch of iPhone opneemt. | Er loopt nooit een dubbele opname. |
| ST-6 | D | Vaste afstand: de klok stopt vanzelf. | Een afstand die geen heel aantal rondes is, krijgt het label "schatting". |
| ST-7 | D | Intervallen, bijvoorbeeld 6 × 4 rondes met 2 rondes rust. | De volgende herhaling start op de rondelijn. |
| ST-8 | D | Doel in rondes. Alleen een signaal, de opname loopt door. | Bij het doel voel je een ander signaal dan bij een ronde. |

### 4.2 Banen en rondelijn

| ID | Prio | Eis | Klaar als |
|---|---|---|---|
| BA-1 | M | Een baan bewaren met naam, plek, lengte, binnen of buiten, en rondelijn. | De baan staat onder Rinks. |
| BA-2 | M | De rondelijn verschuiven, of zetten waar je nu staat. | Je stelt hem één keer in. |
| BA-3 | M | Lengte instellen vanaf 50 m, per 10 m. | Een kleine baan in het dorp werkt net zo als een van 400 m. |
| BA-4 | M | Eén controleronde om de instelling te testen. | De app meldt of hij de ronde herkende. |
| BA-5 | M | Zonder rondelijn kun je toch starten. | Je eerste tik op Lap zet de lijn. |

### 4.3 Rondjes tellen

De techniek staat in hoofdstuk 5.

| ID | Prio | Eis | Klaar als |
|---|---|---|---|
| RO-1 | M | Buitenbaan: tellen met GPS, bevestigd door de bochten. | Voldoet aan de norm in hoofdstuk 11. |
| RO-2 | M | Hal: tellen op bochten, zonder GPS. | Voldoet aan de norm in hoofdstuk 11. |
| RO-3 | M | Haltijden zijn herkenbaar als schatting. | Het label staat bij de sessie. |
| RO-4 | M | Een ronde met de hand toevoegen, op Watch en iPhone. | De tik telt als passage van de lijn. |
| RO-5 | M | Pauze en stilstand tellen niet mee in het gemiddelde. | Een ronde met pauze krijgt een markering. |
| RO-6 | M | De app stelt voor om een te lange ronde te splitsen. | Kiezen kan tussen Split in two en I took a break. |
| RO-7 | M | Elke correctie kan ongedaan worden gemaakt. | De ruwe meting blijft bewaard. |
| RO-8 | D | Een vast rondje buiten herkennen tijdens een lang stuk. | De app vraagt het eerst en zet het nooit zelf om. |
| RO-9 | D | Slagen per ronde, alleen met de iPhone in de achterzak. | Zonder iPhone op zak staat er niets, ook geen nul. |
| RO-10 | L | Officiële transpondertijden koppelen. | Nog uit te zoeken, zie hoofdstuk 12. |

### 4.4 Lang stuk

| ID | Prio | Eis | Klaar als |
|---|---|---|---|
| LS-1 | M | Route, afstand, tijd, snelheid en gemiddelde vastleggen met GPS. | De opname loopt door met het scherm uit. |
| LS-2 | M | Tussentijd per 1 tot 10 km, standaard 5 km. | Je voelt en hoort elke tussentijd. |
| LS-3 | M | Stops herkennen en buiten het gemiddelde houden. | Totale tijd en rijtijd zijn allebei te zien. |
| LS-4 | D | Wind en hoogteverschil tonen. | Zonder gegevens blijft het vak weg. |
| LS-5 | D | Een route bewaren en later vergelijken. | De beste tijd staat onder Rinks. |

### 4.5 Tijdens het rijden

| ID | Prio | Eis | Klaar als |
|---|---|---|---|
| RIJ-1 | M | Rondjes: deze ronde, vorige ronde, verschil met de ronde ervoor, afstand, tijd, hartslag. | Zie scherm 4. |
| RIJ-2 | M | Lang stuk: snelheid, afstand, tijd, gemiddelde. | Zie scherm 7. |
| RIJ-3 | M | Tijden uitspreken via oortjes, aan of uit. | Muziek wordt zachter en gaat daarna verder. |
| RIJ-4 | M | Knoppen tijdens het rijden zijn minstens 64 pt hoog. | Te bedienen met een touchscreenhandschoen. |
| RIJ-5 | M | Na End is alles bewaard, ook als de app stopt of de batterij leeg is. | Er gaat hooguit 10 seconden *(startwaarde)* verloren. |

### 4.6 Terugkijken

| ID | Prio | Eis | Klaar als |
|---|---|---|---|
| TK-1 | M | Per ronde bladeren door een grafiek, sneller is hoger. | Tikken en knoppen werken allebei. |
| TK-2 | M | Lang stuk: kaart, snelheid en tabel per tussentijd. | De tussentijden tellen op tot de rijtijd. |
| TK-3 | M | Lijst met alle sessies, te filteren op ijs of skeeler. | Totaal per maand klopt met de sessies. |
| TK-4 | D | Records per aantal rondes (1, 5, 10, 25) en per afstand (5, 10, 20 km). | Een record uit een haltijd heeft het label "schatting". |
| TK-5 | D | Voortgang over de laatste 8 sessies. | IJs in rondetijd, skeeler in snelheid. |
| TK-6 | D | Delen als plaatje of als tabel met rondetijden. | Begin en eind van een route zijn standaard verborgen. |

### 4.7 Je schaatsen

| ID | Prio | Eis | Klaar als |
|---|---|---|---|
| SC-1 | D | Kilometers per paar bijhouden. | Een sessie telt mee bij het gekozen paar. |
| SC-2 | D | Herinnering voor slijpen of wielen wisselen, zelf in te stellen. | "Vandaag gedaan" zet de teller op nul en is terug te draaien. |

### 4.8 Instellingen en lege schermen

| ID | Prio | Eis | Klaar als |
|---|---|---|---|
| IN-1 | M | Tijden uitspreken, tik op de pols en weergave (automatisch, licht, donker) instellen. | De keuze geldt meteen. |
| IN-2 | M | Toestemmingen bij elkaar, met waar ze voor zijn en de huidige stand. | De stand klopt na een wijziging in iOS. |
| IN-3 | M | Begin en eind van gedeelde routes verbergen, standaard aan, 300 m *(startwaarde)*. | Geldt voor elk gedeeld plaatje. |
| IN-4 | M | Alles verwijderen, met een tweede tik ter bevestiging. | De app meldt dat Apple Gezondheid zijn eigen kopie houdt. |
| IN-5 | D | Alle sessies en rondes exporteren in één bestand. | Het bestand opent in een spreadsheet. |
| LE-1 | M | Een leeg scherm zegt wat er komt en geeft één knop. | Geldt voor Skate, Sessions, Progress en Rinks. |
| LE-2 | D | Voortgang verschijnt pas na 3 sessies *(startwaarde)*. | Tot die tijd staat er hoeveel er nog nodig zijn. |

### 4.9 Als er iets misgaat

Uitgangspunt: **een sessie gaat nooit verloren.** Elke melding zegt eerst wat er nog wel werkt.

| ID | Prio | Situatie | Gedrag |
|---|---|---|---|
| FO-1 | M | Locatie staat uit | Uitleg, knop naar iPhone-instellingen, of alleen tijd opnemen |
| FO-2 | M | Beweging staat uit | Uitleg, knop naar iPhone-instellingen, of zelf rondes tellen |
| FO-3 | M | Zelf tellen | Het hele scherm is de knop. Een ronde is terug te draaien |
| FO-4 | M | GPS valt weg, na 15 seconden *(startwaarde)* | Tijd loopt door, snelheid toont een streepje, het gemiste stuk is een stippellijn met label "schatting" |
| FO-5 | M | GPS nog niet gevonden bij de start, op de Watch | Wachten, of toch starten |
| FO-6 | M | Contact met de Watch valt weg | De Watch neemt zelf door en synchroniseert later |
| FO-7 | D | Watch is leeg | Verder met de iPhone. Beide delen worden één sessie |
| FO-8 | M | Geen rondes gevonden | Zelf het aantal invullen. Dan wel een gemiddelde, geen losse rondetijden |
| FO-9 | M | Sessie korter dan 1 minuut *(startwaarde)* zonder ronde | Vraag: doorgaan, bewaren of verwijderen |
| FO-10 | M | De app stopte tijdens een sessie | Bij openen: doorgaan, bewaren of verwijderen |
| FO-11 | M | Opslaan in Apple Gezondheid mislukt | Sessie blijft in de app, opnieuw proberen kan, nooit dubbel opslaan |

Bij FO-7 gelden de gegevens van de Watch tot het laatste ontvangen punt, daarna die van de iPhone. Komen de Watch-gegevens later alsnog binnen, dan gaan die voor.

---

## 5. Rondedetectie

Dit is het grootste risico van het project. **Bouw en test dit eerst, vóór de schermen.**

| Situatie | Signaal | Ronde telt als | Nauwkeurigheid |
|---|---|---|---|
| Buitenbaan | GPS + bochten | je de lijn in de juiste richting passeert en er ongeveer 360° gedraaid is | Rondetijd per ronde |
| Hal | Bochten (gyroscoop) | twee bochten samen ongeveer 360° zijn | Schatting |
| Lang stuk | GPS | niet van toepassing | Tussentijden op afstand |
| Vast rondje buiten | GPS | je hetzelfde punt twee keer in dezelfde richting passeert, en je akkoord geeft | Rondetijd per ronde |

### Voorgestelde aanpak

1. **Draaiing:** neem de draaisnelheid rond de verticale as uit Core Motion (gyroscoop en zwaartekracht) en tel die op tot een hoek. Filter armbewegingen eruit.
2. **Bocht:** een aaneengesloten draaiing van 110° tot 210° *(startwaarde; de ondergrens was 150°, maar met een arm op de rug meet de pols in de nagemaakte sessies soms minder dan 150° per bocht)*.
3. **Ronde:** twee bochten in dezelfde richting. Buiten moet ook de rondelijn gepasseerd zijn.
4. **Tijdstip buiten:** bereken het moment van passeren tussen twee GPS-punten in.
5. **Tijdstip in de hal:** gebruik steeds hetzelfde punt in de bocht, bijvoorbeeld het einde van de tweede bocht. De ronde wordt dus niet precies op de rondelijn gemeten.
6. **Ondergrens:** negeer rondes die sneller zijn dan 55 km/u *(startwaarde)* op de ingestelde lengte.
7. **Mogelijk gemist:** een ronde van meer dan 1,7 keer de mediaan *(startwaarde)*, zonder stilstand, krijgt het voorstel om te splitsen.

### Lastige gevallen

| Geval | Gewenst gedrag |
|---|---|
| Inrijden op de binnenbaan | Telt als ronde, met label: de afstand wijkt af |
| Omkeren of achteruit rijden | Geen ronde |
| Vallen of stilstaan | Ronde krijgt de markering pauze |
| Arm op de rug, dan weer los | Mag geen extra bocht geven |
| Kompas verstoord door staal in de hal | Kompas niet gebruiken |
| Sporten waarbij je rechtsom rijdt | Richting volgt uit de eerste ronde |

### Watch en iPhone

| | Apple Watch | iPhone |
|---|---|---|
| Rondes tellen | Ja | Ja, in een dichte zak |
| Hartslag | Ja | Alleen met een borstband of Watch |
| Route buiten | Ja | Ja |
| Slagen tellen | Nee, je handen liggen vaak op je rug | Ja, in de achterzak |
| Tijd tijdens het rijden | Op je pols | Via je oortjes |

Slagen tellen met één sensor op de onderrug is in onderzoek bij shorttrackers gedaan. Of een iPhone in een achterzak goed genoeg is, moet uit de eigen test blijken.

---

## 6. Apple Watch-app

De Watch-app is een recorder, geen volledige app.

| ID | Prio | Eis |
|---|---|---|
| WA-1 | M | Starten met rondjes of een lang stuk. |
| WA-2 | M | Werkt zonder iPhone in de buurt en synchroniseert later. |
| WA-3 | M | Tijdens rondjes: deze ronde, vorige ronde, afstand, hartslag. |
| WA-4 | M | Na elke ronde een tik en 3 seconden *(startwaarde)* een vol scherm met je tijd. |
| WA-5 | M | Bediening: pauze, stoppen, ronde toevoegen, scherm vergrendelen. |
| WA-6 | M | Leesbaar met Always On. |

**Niet op de Watch:** geschiedenis, grafieken, banen beheren, records, instellingen.

---

## 7. Koppelingen

**Doel:** elke sessie verschijnt als één volwaardige training in Apple Fitness en Apple Gezondheid, telt mee voor de ringen en komt nooit dubbel voor. De API's zijn op 22 december 2026 gecontroleerd in de SDK van Xcode 27.2 en de documentatie van Apple. Wat afwijkt van de eerste opzet staat onder 7.8.

### 7.1 Training

| ID | Prio | Eis | Klaar als |
|---|---|---|---|
| KO-1 | M | Elke sessie wordt één training van het type schaatssport (`HKWorkoutActivityType.skatingSports`), voor ijs en skeeler. Binnen is `.indoor`, de rest `.outdoor`. | Test T1 en T2. |
| KO-2 | M | Rondes als `HKWorkoutEventType.lap` met begin en eind, route als workoutroute. Rondes overlappen niet. | Test T1 en T2. |
| KO-3 | M | Apple Gezondheid kent één type voor ijs en skeeler. Bewaar het onderscheid in de metadata. | De sport is terug te lezen uit de training. |
| KO-4 | M | Quantivita leest de sessie via Apple Gezondheid en schrijft geen kopie. Herkennen gaat op sync-id, niet op de UUID van de training. | Test T9. |
| KO-5 | L | Trainingsplan uit Quantivita ophalen. | Nog uit te werken. |

### 7.2 Opnemen op de Watch

| ID | Prio | Eis | Klaar als |
|---|---|---|---|
| KO-6 | M | Opnemen met `HKWorkoutSession`, `HKLiveWorkoutBuilder` en `HKLiveWorkoutDataSource`. Niet achteraf aanmaken. | Hartslag en energie komen van het systeem. |
| KO-7 | M | Background mode "Workout processing", en "Audio" voor geluid en trillingen tijdens de sessie. | Tikken en tijden komen door met het scherm uit. |
| KO-8 | M | Pauzeren en hervatten via de `HKWorkoutSession`. | Test T4. |
| KO-9 | M | Na een crash herstellen met `recoverActiveWorkoutSession`, daarna databron en delegates opnieuw instellen (FO-10). | Test T6. |
| KO-10 | M | Start een andere app een training, dan stopt het systeem de onze. De sessie wordt dan bewaard en de app legt het uit. | De opname tot dat moment staat in de app. |
| KO-11 | M | Bij verwijderen (FO-9): `discardWorkout`. Eigen afstandsmetingen voegen we pas bij het afronden toe, zodat er niets van ons achterblijft. | Er is geen training. Hartslag en energie die de Watch zelf vastlegde blijven staan. |

### 7.3 Opnemen op de iPhone, en één schrijver

| ID | Prio | Eis | Klaar als |
|---|---|---|---|
| KO-12 | M | Vanaf iOS 26 met `HKWorkoutSession` op de iPhone. Daaronder met `HKWorkoutBuilder`. | Afhankelijk van hoofdstuk 12, nr. 6. |
| KO-13 | M | Zonder Watch of borstband geen hartslag. Vitaskate schrijft zelf geen energie weg, tenzij er een onderbouwde schatting is. **Besluit 22 december 2026:** op de iPhone schrijven we geen energie. | Het vak blijft leeg, ook geen nul. |
| KO-14 | M | Alleen het apparaat dat opneemt schrijft de training. Doen beide mee, dan start de Watch een gespiegelde sessie en schrijft alleen de Watch. | Test T5. |
| KO-15 | D | Bij overname door de iPhone (FO-7) blijft het één training, met dezelfde sync-id. | De Watch schrijft na opladen geen tweede training. |

### 7.4 Afstand

| ID | Prio | Eis | Klaar als |
|---|---|---|---|
| KO-16 | M | Afstand als `distanceSkatingSports`, met één meting per ronde of tussentijd. | De metingen tellen op tot de afstand in Vitaskate. |
| KO-17 | M | Op een baan: rondes × baanlengte. Op een lang stuk: uit GPS. | Test T1, T2 en T3. |
| KO-18 | M | Het systeem verzamelt buiten zelf schaatsafstand. Zet dat uit met `disableCollection(for:)`, vóór de start. | De afstand telt één keer. |

### 7.5 Rondes, tussentijden en route

| ID | Prio | Eis | Klaar als |
|---|---|---|---|
| KO-19 | M | Tussentijden op een lang stuk zijn `.segment`. Intervalblokken ook (D). | Begin en eind kloppen met Vitaskate. |
| KO-20 | M | Per ronde in de metadata: bron van de meting, en of de tijd een schatting is. | Terug te lezen per ronde. |
| KO-21 | M | Route alleen buiten, via `seriesBuilder(for:)`. In een hal maken we geen route aan. | Test T1. |
| KO-22 | M | Geen `distanceFilter`, hooguit 3 seconden tussen punten, punten met meer dan 50 m onzekerheid weglaten. | Test T2 en T3. |
| KO-23 | M | Geschatte punten tijdens GPS-uitval komen niet in de route (FO-4). | De route bevat alleen gemeten punten. |
| KO-29 | M | Gemiddelde en hoogste snelheid gaan mee als gegevens van de training (`HKMetadataKeyAverageSpeed`, `HKMetadataKeyMaximumSpeed`). Gemiddeld over de tijd in beweging. HealthKit kent geen snelheidsmeting voor schaatsen; de snelheid per punt zit buiten in de route. | Terug te lezen op de training; een meetsprong in de GPS bepaalt de hoogste snelheid niet. |

### 7.6 Metadata

| Sleutel | Waarde |
|---|---|
| `HKMetadataKeyIndoorWorkout` | true of false |
| `HKMetadataKeyWorkoutBrandName` | "Vitaskate" |
| `HKMetadataKeyLapLength` | baanlengte, alleen bij rondjes |
| `HKMetadataKeySyncIdentifier`, `HKMetadataKeySyncVersion` | vast per sessie, en een oplopend nummer |
| `VitaskateSport` | ice, inline |
| `VitaskateSessionKind` | laps, tour, distance, intervals |
| `VitaskateRinkName` | naam van de baan |
| `VitaskateLapSource`, `VitaskateLapIsEstimate` | per ronde |

| ID | Prio | Eis | Klaar als |
|---|---|---|---|
| KO-24 | M | De training, de route en elke afstandsmeting krijgen elk een eigen vaste sync-id met versienummer. | Opnieuw opslaan laat geen losse route of dubbele afstand achter. |

### 7.7 Corrigeren, toestemming en fouten

| ID | Prio | Eis | Klaar als |
|---|---|---|---|
| KO-25 | M | Een correctie blijft in elk geval in Vitaskate bewaard. **Besluit 22 december 2026:** een correctie blijft voorlopig alleen in Vitaskate, met uitleg in de app. Vervangen in Apple Gezondheid gaat pas aan als test T10 slaagt. Zie hieronder. | De training in Apple Gezondheid verandert niet door een correctie, en de app zegt dat erbij. |
| KO-26 | M | Alleen de types vragen die we lezen of schrijven, met uitleg in het Nederlands en Engels. | Zie KW-4 en KW-7. |
| KO-27 | M | Mislukt het opslaan, dan blijft de sessie in de app. Opnieuw proberen gebruikt dezelfde sync-id (FO-11). | Test T7. |
| KO-28 | M | Geeft HealthKit geen training en ook geen fout terug, dan is er wel opgeslagen maar is het toestel vergrendeld. Dat is geen mislukking. | De app vraagt dan niet om opnieuw te proberen. |

**Uitkomst van de proef met vervangen.** Gedaan in de simulator (iOS 27.2) met nagemaakte trainingen, geschreven en vervangen door dezelfde iPhone-app.

| Proef | Uitkomst |
|---|---|
| Zelfde sync-id, hogere versie | Eén training over, met de nieuwe afstand en rondes |
| Hartslag en energie | Gaan alleen mee als je de bestaande metingen opnieuw koppelt. Totalen tellen niet dubbel |
| Route | Moet opnieuw worden toegevoegd. Zonder eigen sync-id blijft de oude route los achter |
| Zelfde sync-id, zelfde versie | Eén training over, maar met een nieuwe UUID |
| Alleen een afstandsmeting vervangen | De training houdt het oude totaal. Dit is dus geen oplossing |
| Zonder sync-id twee keer opslaan | Twee trainingen |

**Nog niet bewezen, alleen te testen op echte toestellen:** of de iPhone een training mag vervangen die de Watch schreef, of de hartslag en energie van de Watch dan opnieuw te koppelen zijn, en wat de ringen doen. Apple schrijft dat een training die op de iPhone wordt opgeslagen de Exercise-ring met de volledige duur verhoogt. Vervangen vanaf de iPhone kan die ring dus veranderen.

### 7.8 Wat afwijkt van de eerste opzet

| Onderwerp | Wat er klopt |
|---|---|
| Verwijderen en "niets opslaan" | `discardWorkout` verwijdert de metingen niet. Hartslag en energie blijven in Gezondheid (KO-11) |
| Route afronden | Een online artikel van Apple roept `finishRoute` aan. Volgens de SDK mag dat niet bij een route uit de workout builder: die sluit vanzelf af met de training |
| Workoutsessie op iPhone | De klasse bestaat sinds iOS 17, maar zelf een sessie starten en herstellen kan pas vanaf iOS 26 |
| Spiegelen | Kan alleen vanaf de Watch worden gestart |
| Baanlengte | Apple heeft er een eigen sleutel voor, dus geen eigen sleutel nodig |
| Toestemming lezen | iOS 27 laat de gebruiker kiezen tussen alles en alleen de laatste 30 dagen. Quantivita kan oudere sessies dan missen |

**Besluit 26 december 2026:** Vitaskate uploadt zelf naar Strava, omdat een training uit Apple Gezondheid daar zonder kaart en zonder afstand aankomt. Koppelen staat bij Instellingen. Na het koppelen gaat elke nieuwe sessie vanzelf mee, als schaatsen of skeeleren, met één ronde per ronde. Buiten is de route gemeten. In een hal is er geen GPS: daar tekent de app de baan op de plek van de ijsbaan (de plek van de baan, anders de grove plek uit de opname) en zegt dat in de beschrijving. De richting van de getekende baan stel je per overdekte baan in, in stappen van 10 graden; zonder keuze ligt hij oost-west. Oudere sessies stuur je zelf, per sessie.

---

## 8. Gegevensmodel

| Object | Belangrijkste velden |
|---|---|
| **Sessie** | id, sport (ijs, skeeler), soort (rondjes, lang stuk, afstand, intervallen), start, einde, rijtijd, afstand, bron (watch, iphone), baan, schaatsen, HealthKit-id |
| **Ronde** | nummer, start, duur, lengte, bron (gps, bocht, handmatig, gesplitst), schatting ja/nee, pauze ja/nee, hartslag, slagen (leeg als niet gemeten) |
| **Tussentijd** | van, tot, duur, gemiddelde snelheid |
| **Baan** | naam, plek, lengte, binnen/buiten, rondelijn, richting |
| **Route** | naam, punten, afstand, beste tijd |
| **Schaatsen** | naam, sport, kilometers totaal, kilometers sinds onderhoud, grens voor herinnering |
| **Correctie** | ronde, soort, tijdstip, oude waarde |

De ruwe sensorgegevens blijven los van de rondes bewaard, zodat een sessie opnieuw berekend kan worden als de detectie beter wordt.

---

## 9. Kwaliteitseisen

| ID | Prio | Eis |
|---|---|---|
| KW-1 | M | Een sessie van 2 uur kost hooguit 25% batterij op de Watch *(startwaarde)*. |
| KW-2 | M | Alles werkt zonder internet, behalve kaartbeeld en wind. |
| KW-3 | M | Gegevens blijven op het toestel en in Apple Gezondheid. Geen account nodig. Wie wil kan inloggen; dan staan profiel en sessies ook op de server van Quantivita (hoofdstuk 14). |
| KW-4 | M | Vraag een toestemming pas met uitleg erbij. De app werkt ook als er een geweigerd wordt, met minder functies. |
| KW-5 | M | VoiceOver, grotere tekst en minder beweging worden ondersteund. |
| KW-6 | M | Kleur is nooit de enige drager van betekenis. |
| KW-7 | M | Nederlands en Engels. De ontwerpen zijn nu in het Engels. |
| KW-8 | M | Geen medische uitspraken en geen oordeel over de veiligheid van natuurijs. |

---

## 10. Vormgeving

Vitaskate volgt de Quantivita-huisstijl. De volledige tokens staan in `design-tokens.json`.

| Rol | Donker | Licht |
|---|---|---|
| Grond | `#0B0F14` | `#E6E9E0` |
| Kaart | `#121821` | `#F4F5F0` |
| Verhoogd vlak | `#1A222D` | `#D9DDD1` |
| Tekst | `#F4F6F8` | `#0B0F14` |
| Gedempte tekst | `#A9B3C1` | `#4B5563` |
| **Framboos, knop** | `#F7819F` | `#F7819F` |
| **Framboos, tekst** | `#F7819F` | `#A3234A` |
| **Framboos, grafiek** | `#F7819F` | `#C9446C` |
| Gelukt, record | `#5EE08A` | `#166534` |
| Let op | `#FFB27A` | `#A0480C` |

- **Letters:** Space Grotesk voor titels en cijfers, Inter voor tekst. Cijfers even breed.
- **Afwijking van de huisstijl:** hartslag is hier neutraal met een hartje, omdat het gewone hartslagrood te dicht bij framboos ligt.
- **Vast beeld:** de ovaal met rondelijn komt terug op het startscherm, tijdens het rijden en bij het delen.
- De Watch heeft altijd een zwarte achtergrond.

### Schermen

| Nr. | Scherm | Bestand | Eisen |
|---|---|---|---|
| 1 | Skate (start) | `Main` | ST-1, ST-4 |
| 2 | New session | `Setup` | ST-1 t/m ST-8, RIJ-3 |
| 3 | Set your lap line | `LapLine` | BA-1 t/m BA-4 |
| 4 | Counting laps | `LiveLaps` | RO-1 t/m RO-4, RIJ-1 |
| 5 | Session: laps | `Summary` | TK-1, RO-9, KO-1 |
| 6 | Check your laps | `FixLaps` | RO-6, RO-7 |
| 7 | On the road | `LiveTour` | LS-1, LS-2, RO-8, RIJ-2 |
| 8 | Session: long stretch | `TourSummary` | TK-2, LS-3 t/m LS-5 |
| 9 | Sessions | `Sessions` | TK-3 |
| 10 | Progress | `Progress` | TK-4, TK-5 |
| 11 | Rinks and routes | `Rinks` | BA-1, LS-5 |
| 12 | Your skates | `Gear` | SC-1, SC-2 |
| 13 | Share | `Share` | TK-6 |
| 14 | Welcome | `Welcome` | KW-4 |
| 15 | Settings | `Settings` | IN-1 t/m IN-5 |
| 16–19 | Lege schermen | `EmptyMain`, `EmptySessions`, `EmptyProgress`, `EmptyRinks` | LE-1, LE-2, BA-5 |
| 20 | Intervals | `LiveInterval` | ST-7 |
| 21 | About estimates | `Estimate` | RO-3 |
| 22 | Location is off | `NoLocation` | FO-1 |
| 23 | Motion is off | `NoMotion` | FO-2 |
| 24 | Count laps yourself | `ManualLaps` | FO-3 |
| 25 | GPS is gone | `GpsLost` | FO-4 |
| 26 | Watch is gone | `WatchLost` | FO-6, FO-7 |
| 27 | No laps found | `NoLaps` | FO-8 |
| 28 | Very short session | `ShortSession` | FO-9 |
| 29 | Session recovered | `Recovered` | FO-10, RIJ-5 |
| 30 | Not in Apple Health | `HealthFail` | FO-11 |
| W1–W6 | Apple Watch | `Watch…` | WA-1 t/m WA-6 |
| W7 | Interval op de Watch | `WatchInterval` | ST-7 |
| W8 | GPS zoeken | `WatchNoGps` | FO-5 |
| W9 | Wachten op iPhone | `WatchWaiting` | WA-2 |

**Alleen in het prototype:** de knop "See what happens on a loop" op scherm 7, en het terugkomen van GPS als je op scherm 25 op Pause tikt. Die komen niet zo in de app.

**Nog niet ontworpen:** vaste afstand tijdens het rijden (ST-6), schaatsen toevoegen, export en de iPad.

---

## 11. Testplan rondedetectie

| Stap | Waar | Hoe |
|---|---|---|
| 1. Opnemen | Hal | 3 sessies van 25 rondes, Watch om en iPhone in de achterzak, ruwe data bewaren |
| 2. Vergelijken | Hal | Transpondertijden, of video bij de rondelijn als er geen transponder is |
| 3. Opnemen | Buitenbaan | 2 sessies van 25 rondes |
| 4. Opnemen | Lang stuk | 2 tochten van minstens 10 km, waarvan één met een herhaald rondje |
| 5. Lastige gevallen | Hal | Pauze, handen los en op de rug, binnenbaan, druk op de baan |

**Norm voor de eerste versie** *(startwaarden)*

| Meting | Buiten | Hal |
|---|---|---|
| Juist aantal rondes | 99% | 98% |
| Afwijking per rondetijd, mediaan | 0,5 s of minder | 1,0 s of minder |
| Afwijking van de afstand op een lang stuk | 2% of minder | niet van toepassing |

**Haalt de hal de norm niet?** Dan toont de app in de hal alleen het aantal rondes en de gemiddelde rondetijd, en geen records per ronde.

### Test Apple Fitness en Gezondheid

Op een echte Watch en iPhone. De simulator heeft geen ringen, geen gekoppelde Watch-sensoren en geen GPS-ontvangst.

| Nr. | Test | Geslaagd als | Eisen |
|---|---|---|---|
| T1 | Hal, 5 rondes | Eén training, binnen, juiste duur en afstand, geen kaart | KO-1, KO-2, KO-17, KO-21 |
| T2 | Buitenbaan, 5 rondes | Kaart zichtbaar, afstand klopt met de rondes | KO-1, KO-2, KO-17, KO-22 |
| T3 | Lang stuk van minstens 5 km | Complete route, afstand hooguit 2% ernaast | KO-17, KO-22 |
| T4 | Sessie met pauze | De pauze telt niet mee in de trainingstijd | KO-8 |
| T5 | Watch zonder iPhone in de buurt | De training verschijnt later, één keer | KO-14, WA-2 |
| T6 | App geforceerd gestopt tijdens de sessie | Herstel levert één training op | KO-9, FO-10 |
| T7 | Opslaan mislukt en opnieuw geprobeerd | Eén training, één route | KO-24, KO-27, KO-28 |
| T8 | Ringen vóór en na de sessie | Energie en beweging tellen één keer | KO-6, KO-18 |
| T9 | Quantivita | Zelfde tijd, afstand, hartslag en rondes | KO-4 |
| T10 | Training van de Watch vervangen vanaf de iPhone | Eén training, met hartslag, energie en route. Ringen gelijk | KO-25 |

**In te vullen na de tests.** We nemen niet aan dat Fitness alles toont. Rondedetails blijven altijd volledig zichtbaar in Vitaskate.

| Gegeven | Opgeslagen in HealthKit | Zichtbaar in Fitness |
|---|---|---|
| Rondes | | |
| Tussentijden | | |
| Naam Vitaskate | | |
| IJs of skeeler | | |
| Afstand | | |
| Route | | |

---

## 12. Risico's en open vragen

| Nr. | Onderwerp | Volgende stap |
|---|---|---|
| 1 | Tellen op bochten is misschien niet nauwkeurig genoeg | Test uit hoofdstuk 11, vóór de bouw van de schermen |
| 2 | Naam Vitaskate: snel gezocht, niets gevonden | Merkenregister (BOIP, EUIPO) en App Store controleren |
| 3 | Transpondertijden: is er een officiële koppeling? | Navragen bij de leverancier |
| 4 | Wind: welke bron en welke kosten? | WeatherKit bekijken |
| 5 | Eigen app, of onderdeel van Quantivita? | Besluit Bryan. Uitgangspunt is nu een eigen app |
| 6 | Minimale versie van iOS en watchOS | **Besloten 22 december 2026:** iOS 26 en watchOS 26. Pas vanaf iOS 26 kan de iPhone zelf een trainingssessie starten en herstellen |
| 7 | Gratis of betaald? | Nog open |

---

## 13. Volgorde van bouwen

1. **Meetproef:** kleine app die alleen sensordata opneemt. Test volgens hoofdstuk 11.
2. **Kern:** rondedetectie, lang stuk, opslag, Apple Gezondheid.
3. **Watch-recorder** en synchronisatie.
4. **Schermen** van de eerste versie: 1 t/m 9, 11, 14 t/m 17, 19, 21 t/m 30. Scherm 26 zonder overname door de iPhone (FO-7).
5. **TestFlight** met een paar schaatsers.
6. **Daarna:** voortgang, schaatsen, delen, vast rondje, intervallen.

### Buiten de eerste versie

Vrienden, klassementen, coaching, trainingsschema's, Android, kunstrijden, ijshockey en skatepark.

## 14. Profiel en account

Toegevoegd op 23 december 2026. Het profiel staat altijd op het toestel. Een account is een keuze: de app werkt zonder precies hetzelfde. Schermen: `40-Profile`, `41-Profile-signed-in`, `42-Edit-profile`.

### 14.1 Profiel

| ID | Prio | Eis | Klaar als |
|---|---|---|---|
| PR-1 | M | Eén profiel per toestel: naam, foto of initialen, sport, vaste baan, baanlengte, gewicht, lengte, geboortejaar, geslacht. Alles is optioneel. | Het profiel opent vanuit Instellingen en is leeg bruikbaar. |
| PR-2 | M | De foto blijft op het toestel en gaat nooit naar de server. | Geen foto in wat de app verstuurt. |
| PR-3 | M | Bij elk lichaamsgegeven staat waar het vandaan komt: zelf ingevuld, een andere Vita-app, Quantivita of Apple Gezondheid. | Zichtbaar op het profielscherm. |
| PR-4 | M | Voorrang: zelf ingevuld, dan een andere Vita-app, dan Quantivita, dan Apple Gezondheid. Apple Gezondheid wordt alleen gelezen als de schaatser daarom vraagt (KW-4). Uitzondering: bij gewicht uit Quantivita of Apple Gezondheid wint de nieuwste meting, net als in Vitaplate. | Rekenregels getest in `ProfileTests`. |
| PR-5 | M | Persoonlijke records worden berekend uit de sessies en niet apart bewaard: snelste ronde op de meest gereden baanlengte, langste sessie, hoogste gemiddelde snelheid over minstens 1 km, afstand en aantal sessies dit seizoen. | Wist je een sessie, dan verdwijnt haar record. |

### 14.2 Account

| ID | Prio | Eis | Klaar als |
|---|---|---|---|
| PR-6 | M | Inloggen kan alleen met Apple. De server controleert Apple's handtekening en dat het bewijs voor deze app is afgegeven. Het account is hetzelfde als dat van Quantivita en de andere Vita-apps bij dezelfde Apple ID. | Een bewijs voor een andere app wordt geweigerd. |
| PR-7 | M | Het bewijs van inloggen staat in de sleutelhanger. Het opent alleen het gedeelde profiel en de gegevens van Vitaskate, niet de rest van het Quantivita-account. | Getest op de server. |
| PR-8 | M | Naam en lichaamsgegevens die de schaatser zelf invult, worden gedeeld met de andere Vita-apps. Per veld wint de laatste wijziging. Wat uit Apple Gezondheid of Quantivita komt, gaat niet terug naar de server. | Een wijziging in de ene app staat na synchroniseren in de andere. |
| PR-9 | M | Sessies gaan als samenvatting naar de server: tijden, afstand, rondes en de uitgedunde route. De ruwe meting blijft op het toestel. Op een ander toestel staan ze als kopie; een gewiste sessie verdwijnt overal. | Rekenregels getest in `testSyncPlan`. |
| PR-10 | M | Vóór het inloggen staat op het scherm wat er naar de server gaat. | Tekst boven en onder de knop van Apple. |
| PR-11 | M | Uitloggen laat alles op het toestel staan. Account verwijderen haalt de gegevens van Vitaskate van de server, na een tweede tik; gebruikt geen andere app het account, dan verdwijnt het helemaal. | Getest op de server. |
| PR-12 | S | Synchroniseren gebeurt vanzelf bij het openen van de app en na een nieuwe of gewijzigde sessie, en kan met de hand. Zonder internet blijft alles werken (KW-2). | Een fout staat bij "Nu synchroniseren". |
| PR-13 | S | Zolang de app in beeld is en je bent ingelogd, meldt de server direct dat er iets veranderd is: het gedeelde profiel, je gegevens in Quantivita of je sessies. De app haalt het dan meteen op. Op de achtergrond gebeurt dit niet; dan geldt PR-12. | Valt de verbinding weg, dan probeert de app het opnieuw en blijft PR-12 werken. |

### 14.3 Nog open

- De lichaamsgegevens worden bewaard en gedeeld, maar Vitaskate rekent er nog niets mee. Een energieschatting op de iPhone is eerder bewust weggelaten.
- De andere Vita-apps moeten het gedeelde profiel nog gaan gebruiken.
- Quantivita schrijft zijn eigen gegevens nog niet naar het gedeelde profiel; Vitaskate leest ze wel.
