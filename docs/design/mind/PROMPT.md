Nieuwe feature: Mindfulness (meditatie, calm down, body scan, open timer) met een
opname-modus, en een overzicht van ALLE mindful momenten uit Apple Health.
Design: bijgevoegde quantivita-mind.zip (pak uit naar docs/design/mind/):
screens/MindHome.dc.html (38), MindSetup.dc.html (39), MindSession.dc.html (40) en
MindSummary.dc.html (41). Lees ze als visuele spec (markup + inline styles = exacte maten,
kleuren, teksten). Accentkleur voor Mind: teal #2E7D74 (sessiescherm: donker #0E2826).
Getallen in de mockups zijn voorbeelddata.

## Werkwijze
- Nieuwe branch: `feature/mindfulness`.
- Begin met een plan (datamodel, HealthKit-types, rechten, minimale OS-versies, randgevallen,
  testplan) en wacht op mijn akkoord. Liever een vraag vooraf dan een aanname.

## 1. Navigatie
- Health-tabbar wordt: Today · Trends · Mind · Log · You. (Progress Index blijft in de
  Training-tabbar.) Meld als dit botst met iets bestaands.
- Op Health › Today een kleine Mind-kaart: mindful minuten vandaag + "Start" (opent 39).

## 2. Mind-overzicht (scherm 38)
- Weekkaart: mindful minuten deze week, streak (dagen op rij met ≥1 sessie), staafjes per dag
  met een stippellijn voor het dagdoel (instelbaar, standaard 10 min), vandaag gemarkeerd.
- Snelstart-tegels: Meditate, Calm down, Body scan, Open timer. Calm down start direct de
  sessie met standaardinstellingen (3 min); de andere openen het setup-scherm.
- "All mindful moments": één chronologische lijst, per dag gegroepeerd, met:
  - mindful sessies uit Apple Health (HKCategoryTypeIdentifier.mindfulSession) van ALLE
    bronnen: Quantivita, Apple Mindfulness (Breathe/Reflect), en andere apps die naar Health
    schrijven. Toon de bron-naam en duur.
  - State of Mind-registraties uit Apple Health (HKStateOfMind, iOS 18+): stemming (valence)
    en labels. Op oudere iOS-versies deze rij weglaten, zonder fout.
  - Quantivita-sessies tonen extra: hartslag begin → eind.
- Filterchips: All / Sessions / State of mind.
- Geen dubbelingen: een Quantivita-sessie die in Health staat, verschijnt één keer.
- Pull-to-refresh; HealthKit-observer zodat nieuwe Apple-momenten vanzelf verschijnen.

## 3. Sessie starten (scherm 39)
- Type (Meditate / Calm down / Body scan / Open timer), duur (3, 5, 10, 15, 20 min of ∞ =
  open einde), geluid (Silence, Rain, Forest – lokale audiobestanden, loopend), intervalbel
  (uit / elke 1, 5, 10 min), schakelaar "Record with Apple Watch" (hartslag tijdens de sessie).
- Laatst gekozen instellingen per type onthouden. Knop "Start · N min".

## 4. Opname-modus (scherm 40)
- Rustig donker scherm; geen tabbar. Bovenaan "Recording · <type>" met rode stip, resterende
  tijd (bij ∞: verstreken tijd).
- Calm down: geleide ademhalingscirkel (in 4 · vast 4 · uit 6), cirkel groeit/krimpt mee met
  de fase, tekst "Breathe in / Hold / Breathe out" + teller; zachte haptiek op elke fase-
  wissel (ook op de Watch). Respecteer "Reduce Motion": dan alleen tekst + teller, geen
  animatie.
- Meditate/Body scan/Open timer: rustige cirkel zonder ademhalingsanimatie; body scan toont
  korte aanwijzingen per lichaamsdeel (tekst, optioneel audio).
- Live hartslag van de Watch (en de startwaarde). Ademhalingen = geleide ademhalingen
  (geteld, niet gemeten); label dat zo.
- Pause / End. Pijl linksboven minimaliseert: sessie loopt door, Resume-balk verschijnt
  (zelfde patroon als bij workouts). Scherm blijft aan (idle timer uit) tijdens de sessie.
- Opname op de Watch: gebruik een HKWorkoutSession met activityType .mindAndBody alleen om
  hartslag te meten; sla aan het eind GEEN workout op (discardWorkout) maar wel een
  HKCategorySample mindfulSession met start/eind. Zet hartslag begin/eind/gem. in de metadata
  en in onze eigen opslag. Controleer dat er geen "Mind & Body"-workout in Fitness verschijnt.
- Zonder Watch: gewoon de timer + mindfulSession opslaan, zonder hartslag.
- Voortijdig stoppen: opslaan met de werkelijke duur (minimum 1 minuut, anders niet opslaan
  en dat kort melden).

## 5. Samenvatting en check-in (scherm 41)
- "Saved to Apple Health", type, duur, tijd. Hartslag begin → eind met verschil, kleine
  hartslaggrafiek. HRV voor → na alleen tonen als Health een HRV-meting heeft van vlak voor
  en na de sessie (we meten HRV zelf niet; anders deze waarde weglaten). Geleide ademhalingen.
- Check-in "How do you feel now?": 7-puntsschaal (Very unpleasant … Very pleasant) + labels
  (Calm, Relieved, Focused, Grateful, Tired, Stressed; meerdere kiesbaar). "Save check-in"
  slaat een HKStateOfMind (kind .momentaryEmotion) op in Apple Health (iOS 18+); op oudere
  versies alleen in onze eigen opslag. "Skip" slaat niets op.

## 6. Watch
- In het Watch-menu een item "Mindfulness" met dezelfde snelstarts; tijdens de sessie op de
  Watch: ademhalingscirkel, resterende tijd, hartslag, End. Sync met de iPhone zoals bij
  workouts.

## 7. Rechten
- HealthKit: lezen + schrijven mindfulSession, lezen hartslag en HRV, lezen + schrijven
  State of Mind (iOS 18+). Vraag pas bij de eerste sessie, met uitleg: "So your sessions count
  as mindful minutes in Apple Health."

## 8. Testen (verplicht)
- Unit: streak- en weektotalen (sessies over middernacht, meerdere bronnen), dedupe,
  ademhalingsfases/timing, minimum-duur, mapping van de 7-puntsschaal naar valence (-1…1).
- UI-test: Calm down starten → minimaliseren → Resume → End → check-in opslaan → sessie staat
  bovenaan in "All mindful moments".
- Op echt device (iPhone + Watch): sessie met hartslag → in Apple Health › Mindful Minutes
  met bron Quantivita; GEEN workout in Fitness; State of Mind zichtbaar in Health. Een Breathe-
  sessie uit de Apple Mindfulness-app verschijnt in de lijst.
- Reduce Motion aan → geen animatie. Light/dark (sessiescherm altijd donker), grote Dynamic
  Type, VoiceOver leest de ademfase voor.
- Volledige testsuite groen.
Rapporteer per scenario geslaagd + hoe getest (met screenshots uit Apple Health), en wat je
bewust NIET hebt aangepakt.
