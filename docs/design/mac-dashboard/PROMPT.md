# Prompt voor Claude Chat: schermontwerpen Quantivita voor Mac

Plak alles onder de lijn in een nieuwe chat en voeg de zeven screenshots van het Garmin-dashboard toe.

---

Ontwerp de schermen van Quantivita voor Mac: een persoonlijk trainingsdashboard met een eigen pagina per sport. Ik ben de enige gebruiker en open het om te zien hoe mijn training loopt, wat er veranderd is en wat ik deze week nog moet doen.

Quantivita bestaat al als iPhone-app. Die leest Apple Health, Strava en mijn krachttraining (Progressa) uit. De Mac-versie leest dezelfde gegevens en is bedoeld om terug te kijken en te vergelijken, niet om workouts op te nemen.

## De bijgevoegde screenshots

Dit is een dashboard dat iemand anders voor zijn Garmin-data maakte. Neem de opbouw over:

- een overzicht met één kaart per sport, die doorklikt naar de pagina van die sport
- per sport dezelfde indeling: kerncijfers boven, daaronder volume per maand, losse sessies en de trend
- één periodekeuze rechtsboven die voor de hele pagina geldt
- een trainingsplan met doel, aftelling en voortgang per sport

Doe dit anders:

- De stijl is van Quantivita (zie hieronder), niet de blauwgrijze kaarten en emoji-iconen uit de screenshots.
- De screenshots tonen alleen cijfers. Ik wil dat elke pagina ook zegt wat die cijfers betekenen.
- Een stijging van 3000% ten opzichte van bijna niets is geen informatie. Toon een verschil alleen als de vorige periode genoeg data heeft, en anders "Not enough data yet".
- Geen grafieken met twee verschillende y-assen. Zet ze onder elkaar op dezelfde tijd-as.
- Geen vloeiende curves die waarden suggereren die er niet zijn. Verbind meetpunten met rechte lijnen en laat gaten open.

## Insights

Een insight is één zin met een conclusie, het bewijs erbij en een link naar de grafiek waar het uit blijkt. Bijvoorbeeld:

- "You run the same pace at a lower heart rate. Easy runs around 5:45 /km averaged 148 bpm in October and 141 bpm this month."
- "Your long ride is growing faster than your weekly volume. It was 58% of last week's distance."
- "Bench press has been flat for 5 weeks. Estimated 1RM stayed between 82 and 84 kg."

Regels:

- Maximaal drie per pagina, belangrijkste eerst. Is er niets bijzonders, dan staat er "Nothing unusual this period."
- Altijd met de periode en de getallen waarop het berust.
- Beschrijf wat er te zien is. Beweer geen oorzaak, voorspel geen blessures en geef geen medisch advies.
- Een berekende waarde (geschat 1RM, trainingsbelasting) is herkenbaar als schatting.

## Zo realtime mogelijk

Dit is een harde eis: Quantivita synct zo realtime mogelijk met Apple Health en Apple Watch. Nieuwe gegevens verschijnen vanzelf, zonder dat ik ververs of op een syncknop druk. De route is Apple Watch → iPhone → server → Mac. De Mac kan Apple Health niet zelf uitlezen, en Apple bepaalt mede hoe snel de Watch en iPhone gegevens doorgeven. Ontwerp daarom voor deze situaties:

- **Tijdens een workout die Quantivita op de Watch opneemt:** bovenaan Overview staat een livekaart met sport, verstreken tijd, hartslag, afstand en tempo of snelheid. Bij kracht zijn dat de huidige oefening en set. De kaart is ook vanaf andere pagina's bereikbaar via een kleine live-indicator in de zijbalk.
- **Na een workout:** de workout verschijnt vanzelf in de lijst, en totalen en insights werken zichzelf bij. Markeer kort wat nieuw is, zonder dat de pagina verspringt of mijn scrollpositie verliest.
- **De rest van de dag:** stappen, energie en hartslag lopen bij zodra ze binnenkomen. Elke waarde van vandaag laat zien hoe oud hij is, bijvoorbeeld "72 bpm · 4 min ago".
- **Syncstatus onderaan de zijbalk:** "Live", "Updated 2 min ago" of "iPhone not reachable · last data 14:32". Een klik toont per bron (Apple Watch, iPhone, Strava, Progressa) wanneer er voor het laatst iets binnenkwam.

Gebruik "Live" alleen als er op dat moment echt gegevens binnenstromen. Valt de verbinding weg, dan blijft de laatste waarde staan, gedempt en met tijdstip.

## Schermen

Venster van 1440 × 900 met vaste zijbalk links van ongeveer 220 px.

Zijbalk: Overview, Plan · **Sports:** Running, Cycling, Strength, Skating · **Health:** Heart, Sleep, Recovery, Body · onderaan All workouts en Settings. Een sport verschijnt alleen als er workouts van zijn, dus de lijst moet ook werken met twee of met zeven sporten.

Periodekeuze op elke pagina, behalve Plan en het workoutdetail: 30 days, 90 days, This year, All time. Daarnaast een schakelaar "Compare with previous period".

**1. Overview**
Loopt er een workout, dan staat de livekaart bovenaan. Daarna de insights. Daaronder een kaart per sport met afstand (of volume bij kracht), sessies en tijd, plus een klein verloop. Dan trainingsuren per week, gestapeld per sport. Een smalle strook met herstel, slaap, HRV en rusthartslag, elk tegen mijn normale bereik. Tot slot de laatste vijf workouts.

**2. Running**
Kerncijfers: afstand, sessies, tijd, gemiddeld tempo, gemiddelde hartslag. Insights. Volume per week of maand. Tempo per run met een trendlijn, waarbij sneller hoger staat. Daaronder, op dezelfde tijd-as, de hartslag. Tijd per hartslagzone (Z1 tot en met Z5). Beste tijden op 1, 5 en 10 km en halve marathon. Een tabel met alle runs, sorteerbaar.

**3. Cycling**
Zelfde indeling, met snelheid in km/u in plaats van tempo. Verder vermogen (gemiddeld en normalized), cadans, langste rit en hoogtemeters. Maak onderscheid tussen binnen en buiten: binnenritten hebben geen hoogtemeters. Ritten zonder vermogensmeter tonen geen leeg vermogensveld.

**4. Strength**
Kerncijfers: sessies, sets, volume in kg, tijd. Insights. Sets per spiergroep per week. Verloop van het geschatte 1RM voor een gekozen oefening, met records gemarkeerd. Een lijst van oefeningen met laatste prestatie en verandering.

**5. Skating**
Kerncijfers: afstand, sessies, tijd, gemiddelde snelheid. Insights. Rondetijden binnen een sessie en het verloop van de beste ronde. Maak onderscheid tussen ijs en weg.

**6. Workout detail**
Eén hardlooptraining. Links de samenvatting en de kilometertijden, rechts de route op een kaart. Daaronder tempo, hartslag en hoogte onder elkaar op dezelfde as, met één cursor die door alle drie loopt. Vergelijking met eerdere runs van ongeveer dezelfde afstand.

**7. Plan**
Doel met datum en aantal resterende dagen. Deze week per sport: gepland en gedaan. Weekrooster van maandag tot en met zondag, waarin een sessie gepland, gedaan of gemist is. Daaronder de komende weken ingeklapt, met fase en totale uren.

## Stijl

Donker is de standaard. Maak de Overview ook in licht.

| Gebruik | Donker | Licht |
|---|---|---|
| Achtergrond | `#0B0F14` | `#F6F7F2` |
| Kaart | `#121821` | `#FFFFFF` |
| Verhoogd vlak, veld, hover | `#1A222D` | `#EBEEE3` |
| Rand | `rgba(255,255,255,0.10)` | `rgba(11,15,20,0.12)` |
| Tekst | `#F4F6F8` | `#0B0F14` |
| Gedempte tekst | `#A9B3C1` | `#4B5563` |
| Mint als vlak: primaire knop (tekst erop `#0B0F14`) | `#4FE3C1` | `#4FE3C1` |
| Mint als tekst of icoon: actieve navigatie, link | `#4FE3C1` | `#0F766E` |
| Zware inspanning, waarschuwing | `#FFB27A` | `#A0480C` |
| Hartslag, nergens anders voor | `#FF8A8A` | `#B91C1C` |
| Slaap, herstel, informatie | `#5EC8FF` | `#0369A1` |
| Gelukt, record | `#5EE08A` | `#166534` |

Sportkleuren op donker, overal hetzelfde: Running `#A99BFF`, Cycling `#C8F25A`, Strength `#FFC857`, Skating `#F7819F`. Kies voor licht zelf donkerdere varianten met voldoende contrast. Gebruik de sportkleur in grafieken en iconen, niet als achtergrond van hele kaarten. Mint is geen sportkleur.

- Titels en cijfers in Space Grotesk 600, met cijfers van gelijke breedte. Overige tekst in Inter.
- Paginatitel 40 px, kaarttitel 20 px, kerncijfer 28 px, tekst 14 tot 16 px, labels 12 px in hoofdletters.
- Kaarten met hoeken van 16 px en 20 px binnenruimte, 24 px tussen kaarten en 32 px paginamarge. Geen schaduw op kaarten, geen verlopen.
- Dunne lijniconen in één stijl.
- Het moet voelen als een Mac-app: vensterknoppen linksboven, hover op rijen en grafiekpunten, compacte tabellen.
- Kleur is nooit het enige verschil. Gebruik ook vorm, label of arcering.

Alle tekst in de app is Engels. Gebruik kilometers, kilo's, 24-uursnotatie en maandag als eerste dag van de week.

## Voorbeelddata

Verzin één samenhangende set trainingen en gebruik die in alle schermen. De totalen op Overview moeten kloppen met de sportpagina's, en tempo met afstand en tijd. Maak het realistisch, dus ook met een rustige week, een gemiste training en een dag zonder hartslagdata. Vermeld dat het voorbeelddata is.

## Oplevering

Werk in twee stappen:

1. Maak eerst Overview en Running, donker, als één klikbare HTML-pagina met werkende zijbalk en periodekeuze. Voeg een schakelaar toe waarmee ik Overview met en zonder lopende workout kan bekijken, en laat de livewaarden dan bewegen. Zet eronder in een paar zinnen welke keuzes je maakte en waar je twijfelt. Wacht dan op mijn reactie.
2. Werk na mijn akkoord de andere schermen uit in dezelfde stijl, met Overview in licht. Voeg vier toestanden toe: een sport met pas twee workouts, een pagina die laadt, een workout waarvan de verbinding halverwege wegvalt, en een iPhone die al drie dagen niets heeft doorgegeven.

Alles moet ook bruikbaar blijven bij een venster van 1100 px breed.
