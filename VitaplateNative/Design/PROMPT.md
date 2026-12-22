# Bouw Vitaplate

Je bouwt Vitaplate, een iPhone-app om eten te loggen: één dagmaximum in kcal, drie macro's en verder zo min mogelijk. Het is een eigen app in de Quantivita-familie, naast Quantivita, Vitaride en Progressa. Het ontwerp is af en zit in deze map. Bouw de app zo dat hij er hetzelfde uitziet en zich gedraagt zoals hieronder staat.

## Wat er in deze map zit

| Map of bestand | Inhoud |
|---|---|
| `schermen/dark`, `schermen/light` | Alle 13 schermen als PNG op 2x (390 pt breed) |
| `schermen/toestanden` | Belangrijke tussenstanden: typen, waarschuwing, alleen calorieën, dag boven het maximum |
| `SCHERMEN.md` | Per scherm de functies en waar elke knop heen gaat |
| `merk/tokens.json` | Kleuren, typografie, afstanden en hoekradii |
| `merk/` | Logo en app-icoon |
| `bron/` | HTML van het ontwerp, om exacte maten en formules op te zoeken. Neem de HTML niet over in de app |

Bij verschil geldt: gedrag volgt deze prompt, uiterlijk volgt de PNG's, exacte waarden komen uit `tokens.json`.

## Begin zo

1. Lees deze prompt en `SCHERMEN.md`, en bekijk alle PNG's.
2. Heb je toegang tot de code van Quantivita? Neem dan de projectopzet, naamgeving en bruikbare onderdelen over. Verander niets in Quantivita zelf.
3. Stel de open vragen onderaan en kom met een kort plan per fase. Begin pas met bouwen na mijn akkoord.
4. Werk daarna per fase. Na elke fase: bouwen, tests draaien, screenshots in dark en light naast het ontwerp leggen, en kort melden wat klaar is en wat afwijkt.
5. Commit lokaal in kleine stappen. Push of upload niets zonder mijn akkoord.

## Techniek

- SwiftUI, iPhone, iOS 17 of hoger, staand.
- SwiftData voor opslag op het toestel. Versie 1 heeft geen account en geen server.
- HealthKit voor gewicht, verbruik en voeding. VisionKit voor de barcodescanner.
- Open Food Facts als productdatabase, via een protocol (`FoodDatabase`), zodat er later een bron bij kan.
- Zet alle rekenregels in losse, pure Swift-types zonder UI, met unit tests.
- Gebruik zo min mogelijk externe packages. Leg elk package eerst voor.

## Gegevens

- **Food**: naam, merk, eenheid (g of ml), waarden per 100 (kcal, eiwit, koolhydraten, vet; optioneel verzadigd vet, vezels, zout), gebruikelijke portie, barcodes (meerdere mogelijk), favoriet, bron (Open Food Facts of zelf gemaakt).
- **Recipe**: naam, aantal porties, ingrediënten (food + hoeveelheid), favoriet.
- **SavedMeal**: naam en een vaste set producten met hoeveelheden, bijvoorbeeld een doordeweeks ontbijt.
- **LogEntry**: datum, eetmoment, naam, hoeveelheid en de voedingswaarden **zoals ze waren bij het loggen**. Past iemand later een product of recept aan, dan verandert de geschiedenis niet.
- **Plan**: maximum op rustdagen, trainingsdagen, extra kcal, eiwit en vet in gram, doelgewicht, tempo, en een ingangsdatum. Een wijziging maakt een nieuw plan vanaf vandaag. Oude dagen houden hun eigen maximum.
- **MealSlot**: de zeven eetmomenten met aan of uit.

Bereken met ongeronde waarden en rond pas af bij het tonen: kcal en macro's op hele getallen, verzadigd vet en zout op één decimaal, tempo op twee.

## Rekenregels

**Portie:** waarde per 100 × hoeveelheid ÷ 100.

**Recept, per portie:** som van alle ingrediënten ÷ aantal porties.

**Dagmaximum:** maximum op rustdagen, plus de extra kcal als die weekdag een gekozen trainingsdag is. De gekozen dagen tellen, niet of er die dag echt getraind is.

**Macro's:** eiwit en vet zijn vaste grammen. Koolhydraten = (dagmaximum − eiwit × 4 − vet × 9) ÷ 4, minimaal 0. Op rustdagen komen de koolhydraten dus lager uit.

**Doel naar plan:**
- Verschil per dag = tempo in kg per week × 7700 ÷ 7. Optellen bij aankomen, aftrekken bij afvallen.
- Gemiddeld per dag = gemiddeld verbruik ± dat verschil.
- Maximum op rustdagen = gemiddeld − extra kcal × aantal trainingsdagen ÷ 7, afgerond op 50.
- Aantal weken = verschil in gewicht ÷ tempo, naar boven afgerond.
- Verandert het doel, dan rekent het plan mee. In het prototype gebeurt dat nog niet.
- Past iemand het maximum daarna zelf aan, dan blijft die keuze staan. Toon het effect in kg per week.

**Gemiddeld verbruik:** actieve plus rustenergie uit Apple Health, gemiddeld over de laatste 28 dagen. Laat dagen zonder complete meting weg. Bij minder dan 7 bruikbare dagen: schat met Mifflin-St Jeor en een activiteitsniveau dat de gebruiker kiest, en zeg erbij dat het een schatting is.

**Controlewaarden** bij verbruik 2.550, gewicht 77,9 kg, doel 80,0 kg, tempo 0,15 kg en 4 trainingsdagen met 200 extra:

| Uitkomst | Waarde |
|---|---|
| Gemiddeld nodig | 2.715 kcal |
| Maximum op rustdagen | 2.600 kcal |
| Maximum op trainingsdagen | 2.800 kcal |
| Werkelijk weekgemiddelde | 2.714 kcal |
| Koolhydraten bij 140 g eiwit en 80 g vet | 380 g op trainingsdagen, 330 g op rustdagen |
| Duur | 14 weken |

Maak hier unit tests van.

## Grenzen voor de veiligheid

- Het plan gaat nooit onder de rustenergie van de gebruiker, afgerond naar boven op 50. In het ontwerp is dat 1.850 kcal, maar bereken het per persoon.
- Het doelgewicht kan niet onder een BMI van 18,5 uitkomen.
- Toon de waarschuwing 'Choose a slower pace' bij meer dan 1 kg per week afvallen, meer dan 0,5 kg per week aankomen, of als het plan de ondergrens raakt.
- Boven het maximum eten is geen fout. Geen rood, geen streaks, geen straffende tekst. Toon rustig hoeveel erboven, zoals in het weekscherm.
- Geen medische claims. Noem het plan een schatting.

## Getallen invoeren

Dit is belangrijk en geldt voor elk onderstreept getal: porties, plan, doel en recepten.

- Tik op het getal: het toetsenbord opent en de waarde is geselecteerd, zodat je meteen kunt typen.
- Accepteer zowel komma als punt als decimaalteken.
- Alles op het scherm rekent mee tijdens het typen.
- Leeg of ongeldig bij het sluiten: zet de vorige waarde terug. Buiten de grenzen: zet op de dichtstbijzijnde grens.
- De knoppen − en + blijven ernaast werken. Ingedrukt houden telt door.
- Voeg een knop 'Done' toe boven het cijfertoetsenbord.

Maak hier één herbruikbaar onderdeel van.

## Barcodes en producten

- Zoek een code eerst in de eigen producten en daarna in Open Food Facts.
- Gevonden: open Portion met de gebruikelijke portie ingevuld. Niet gevonden: open het scherm voor een onbekende barcode.
- Na aanmaken of koppelen herkent de volgende scan het product, ook zonder internet.
- Bij geen verbinding: zeg dat, en bied zelf aanmaken en alleen calorieën aan. Verwar dit niet met 'product bestaat niet'.
- Vertrouw de database niet blind. Ontbreken kcal of macro's, laat ze dan invullen voordat er gelogd wordt.
- Lees de actuele regels van Open Food Facts voor gebruikslimieten, User-Agent en bronvermelding, en houd je eraan. Zoek niet bij elke toetsaanslag, en bewaar opgehaalde producten op het toestel.

## Apple Health en Quantivita

- Lees: gewicht, actieve energie, rustenergie, lengte, geboortedatum en geslacht. Schrijf: energie, eiwit, koolhydraten en vet, en de extra waarden als ze bekend zijn.
- Wijzigen of verwijderen in Vitaplate werkt ook door in Apple Health. Sla niets dubbel op.
- Vraag toestemming pas als iemand op Connect tikt. De app moet volledig werken zonder toestemming.
- Je kunt in HealthKit niet zien of leesrechten geweigerd zijn. Toon dan 'geen gegevens gevonden' met uitleg.
- Het ontwerp noemt Quantivita als bron voor het verbruik. Haal het in versie 1 uit Apple Health en noem dan ook Apple Health als bron in de schermen. Laat de knop Connect voor Quantivita pas zien als er een echte koppeling is.

## Uiterlijk

- Dark en light volgen de instelling van iOS. Zet alle kleuren als kleurenset in de asset catalog, geen losse hexwaarden in de code.
- Space Grotesk voor titels en getallen, Inter voor tekst. Neem beide fonts op in de app, met hun licentie. Gebruik cijfers met vaste breedte.
- In light is honinggeel alleen een vlak met donkere tekst erop. Voor tekst en grafieken gelden de aparte tokens `honey-text` en `honey-data`.
- Nooit puur wit als achtergrond in light. Geen verlopen, geen schaduw op kaarten.
- Gebruik SF Symbols, gewicht medium. Tikvlakken minimaal 44 × 44 pt.
- De tabbalk heeft Today, Week, Foods en Plan, met de ronde plusknop in het midden. De plusknop opent Log food als sheet en is zelf geen tab.
- Ondersteun Dynamic Type, VoiceOver en Verminder beweging. Een ring of balk krijgt een label met de echte waarden.
- De PNG's tonen lange schermen in hun geheel. In de app scrollt de inhoud en blijven de tabbalk en de knoppenbalk onderaan staan.

## Taal

- Schermteksten in het Engels, zoals in het ontwerp. Zet alles in een String Catalog, zodat Nederlands later kan.
- Getallen en datums volgen de regio van het toestel: 1,575 in het ontwerp wordt 1.575 op een Nederlandse iPhone.
- Kort en concreet, zonder uitroeptekens.

## Niet overnemen uit het ontwerp

- Alle namen, producten en getallen zijn voorbeelden. Zet ze alleen in previews en testdata.
- De links 'See: product found' en 'See: not found' in `bron/Scanner.dc.html` waren er alleen om door het prototype te klikken.

## Fases

1. **Basis:** project, kleuren, fonts, onderdelen (kaart, knop, getalinvoer, segment, balk, ring), tabbalk, datamodel en rekenregels met tests.
2. **Loggen:** Today, Log food, Portion, Add your own, Foods, eetmomenten. Werkt volledig zonder internet met eigen producten.
3. **Producten:** Open Food Facts, scanner, onbekende barcode.
4. **Plan:** Goal, Plan, trainingsdagen, Week.
5. **Recepten en opgeslagen maaltijden**, en 'Same as yesterday'.
6. **Apple Health**, Welcome en de eerste start.
7. **Afwerking:** lege en foutstanden, toegankelijkheid, app-icoon, privacyteksten, klaar voor TestFlight.

'Scan label' (voedingswaarden van een etiket lezen) hoort bij fase 7. Tot die tijd laat je die knop weg.

## Klaar als

- Alle 13 schermen werken in dark en light en lijken op de PNG's.
- De controlewaarden hierboven kloppen in de tests.
- Loggen, wijzigen en verwijderen werkt zonder internet en zonder Apple Health.
- Een product loggen dat je vaker eet kost vanaf Today hoogstens drie tikken.
- Er zijn ontwerpen gemaakt voor de lege standen die nog ontbreken: eerste dag zonder eten, geen plan, geen zoekresultaat, geen internet, geen cameratoegang. Volg de bestaande stijl en leg ze voor.

## Open vragen aan mij

1. Bundle-ID, en komt de app in hetzelfde Apple-team als Quantivita? Dat is nodig voor een latere koppeling.
2. Is de naam Vitaplate beschikbaar in App Store Connect?
3. Open Food Facts bevat vooral verpakte producten. Welke bron gebruiken we voor losse producten zoals zalm, aardappelen en fruit? Onderzoek onder andere NEVO, inclusief de gebruiksvoorwaarden, en doe een voorstel.
4. Moeten eetgegevens uit Progressa mee naar Vitaplate? Zo ja, bekijk eerst waar die staan en maak een apart plan.
