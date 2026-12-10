Nieuwe feature: een lopende workout altijd terug kunnen openen.
Het design zit in de bijgevoegde quantivita-resume.zip (pak uit naar docs/design/resume/):
screens/TrainingActive.dc.html (scherm 26) en screens/ResumeBar.dc.html (scherm 27).
Lees de .dc.html-bestanden als visuele spec (markup + inline styles = exacte maten, kleuren, teksten).
Gebruik het bestaande nieuwe design system; niets uit de oude UI.

## Gedrag
1. Er is maximaal één lopende workout tegelijk. Bron van waarheid: de lokaal opgeslagen
   workout met status in_progress (persist na elke wijziging), gesynchroniseerd met de backend.
2. Training › Today (scherm 26), zolang er een workout loopt:
   - Bovenaan een indigo kaart "WORKOUT IN PROGRESS": naam, starttijd, live timer
     (berekend uit started_at, niet een losse teller), aantal oefeningen en sets,
     de laatst gelogde set.
   - Primaire knop "Resume workout" → opent Workout in progress (scherm 8) op dezelfde
     workout, scrollpositie bij de laatst gebruikte oefening.
   - "Finish now" → Finish workout (scherm 12). "Discard…" → bevestiging
     ("Discard this workout? Logged sets will be deleted.") → workout verwijderd/discarded,
     ook in de backend en Progressa.
   - "Start workout", "Repeat last" en "From sequence" zijn verborgen; in plaats daarvan
     de uitleg "Starting another workout is off while this one runs."
3. Resume-balk (scherm 27) op ALLE andere tabs in beide modi (Health en Training), zolang er
   een workout loopt: vaste balk direct boven de tabbar (16 pt marge, hoogte 60, radius 18,
   indigo), met groene stip, naam + "in progress", aantal sets + laatste oefening, live timer
   en knop "Resume". Hele balk is tikbaar. Niet tonen op Training › Today (daar staat de kaart)
   en niet in de workout zelf. Scroll-content krijgt extra ondermarge zodat niets onder de
   balk valt.
4. Workout in progress heeft linksboven een terugknop die de workout NIET afsluit; hij blijft
   lopen en verschijnt als kaart/balk. Alleen Finish of Discard beëindigt hem.
5. App gekild of herstart terwijl een workout loopt → bij openen staat de kaart/balk er
   gewoon, timer klopt. Workout ouder dan 12 uur → bij openen vragen:
   "Finish at <laatste set-tijd>" / "Resume" / "Discard".
6. Toegankelijkheid: de balk heeft één accessibility-label ("Resume workout in progress:
   Push day, 24 minutes"); de timer wordt niet elke seconde voorgelezen.

## Testen (verplicht, zie mijn eerdere testeisen)
- Unit: er kan geen tweede in_progress workout ontstaan; timer = now − started_at.
- UI-test: start workout → set loggen → terug → kaart op Today → naar Log-tab → balk zichtbaar
  → Resume → zelfde workout met dezelfde sets → Finish → kaart en balk weg, workout in de log.
- UI-test: Discard via de kaart → workout weg, niets in de log, ook niet als lopend in Progressa.
- Handmatig: app killen tijdens workout → openen → hervatten werkt; light/dark; iPhone SE en
  16 Pro Max; balk overlapt nergens met content of tabbar.
Rapporteer per scenario geslaagd + hoe getest, en de volledige testsuite-uitslag.

## Daarnaast: alle "Upload to Strava" consistent, en op één plek geregeld
Nu staat "Upload to Strava" op meerdere plekken (Workout log, workout-kaarten, Workout detail,
Finish workout, Training today/log, Sync center, Merge) en die gedragen zich niet allemaal gelijk.

1. Eén plek voor de logica: één StravaUploadService (of vergelijkbaar) die de status per workout
   bepaalt en uploads uitvoert, retryt en bijhoudt. Geen upload-code meer in views of
   view-models van individuele schermen. Zoek alle bestaande upload-calls op en laat ze via
   deze service lopen; meld welke je hebt samengevoegd of verwijderd.
2. Eén flow: elke knop opent hetzelfde Upload to Strava-scherm (scherm 3: titel, sporttype,
   zichtbaarheid, wat mee gaat, oefening-matching). Uitzondering: "Save & upload to Strava"
   bij Finish en "Upload all ready" in de Sync center gebruiken de opgeslagen standaard-
   instellingen zonder scherm, maar wel via dezelfde service. Ontbreekt er een oefening-match,
   dan opent toch het Upload-scherm bij die oefening.
3. Eén component: gebruik overal hetzelfde StravaUploadButton/StravaStatusRow-component met
   dezelfde staten, teksten en kleuren:
   - Not on Strava → oranje knop "Upload" (#C73B00, witte tekst)
   - Needs exercise match → "Fix & upload" (opent scherm 3 bij de oefening)
   - Uploading… → spinner, niet tikbaar
   - On Strava ✓ → groen, tik opent de activiteit op Strava
   - Failed → "Retry" + korte reden
   - Split run → indigo "Merge" (geen upload tot er gemerged is)
   Dezelfde workout toont op elk scherm dezelfde status (één bron van waarheid, live bijgewerkt).
4. Eén duidelijk overzicht: de Strava sync center (scherm 5) is dé plek om alles rond Strava
   te zien en te regelen (te uploaden, te mergen, mislukt, geüpload, exercise matches,
   auto-upload). Bereikbaar via You › Connections › Strava en via de Strava-kaart in de
   Workout log. Andere schermen tonen alleen de status + knop voor die ene workout.
5. Testen: unit tests voor de statusbepaling en de staten-overgangen; UI-test die één workout
   via de log-kaart uploadt en daarna op log, detail, Training log en Sync center dezelfde
   status "On Strava" laat zien; test dat een dubbele tik geen dubbele upload geeft.
