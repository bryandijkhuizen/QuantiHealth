Vier problemen. Werk ze af in deze volgorde, met dezelfde aanpak als bij de crash:
eerst reproduceren en de oorzaak met bewijs vaststellen, dan een test die faalt, dan de fix.
Geen fix op basis van een vermoeden. Nieuwe branch: `fix/progressa-finish-resume-sleep`.
Begin met een korte analyse per probleem en wacht op mijn akkoord voordat je code wijzigt.

## 1. Workout blijft openstaan in Progressa na Finish (BLOKKEREND)
Na "Finish workout" in Quantivita blijft de workout in Progressa "In Progress". Omdat er
maar één workout tegelijk open mag staan, kan ik daarna geen nieuwe starten. Een eerdere fix
heeft dit niet opgelost.

Oorzaak vaststellen (meld met bewijs):
- Log het volledige request en response van de Finish-call naar Progressa (endpoint, method,
  body, statuscode, response body). Plak een voorbeeld in je rapport.
- Lees daarna de workout terug uit Progressa: welk veld bepaalt "in progress"
  (ended_at/finished_at, status, een apart finish-endpoint)? Wordt dat veld door onze call
  echt gezet?
- Controleer of Finish de BESTAANDE workout bijwerkt (zelfde id als bij Start) en niet een
  nieuwe aanmaakt, en of de call niet stil faalt (ingeslikte fout, verkeerde thread, call
  pas na het sluiten van het scherm zodat hij wordt geannuleerd).
Fix:
- Finish = één call die de workout in Progressa echt afrondt, gevolgd door een read-back.
  Pas als de read-back "afgerond" bevestigt, toont de app "Workout complete".
- Lukt het niet: lokaal als afgerond markeren, in een retry-queue zetten en een nette
  melding tonen. Nooit stil falen.
- Integratietest tegen de echte (test-)Progressa-backend: start → set → finish → read-back
  heeft ended_at/status finished → direct een nieuwe workout starten lukt.

## 2. "Resume workout" is nergens te zien
De Resume-functie uit de eerdere opdracht (screens TrainingActive.dc.html en
ResumeBar.dc.html) staat nergens. Zoek uit of hij nooit gebouwd is of niet getoond wordt
(bijv. omdat de lopende workout niet als zodanig herkend wordt), en meld dat.
Bouw/fix:
- Eén bron van waarheid voor "er loopt een workout": de lokaal opgeslagen workout met status
  in_progress, aangevuld met de open workout in Progressa (als Progressa er één heeft die wij
  lokaal niet kennen, die ook tonen).
- Training › Today: de indigo kaart "Workout in progress" met Resume / Finish now / Discard.
- Resume-balk boven de tabbar op alle andere tabs (Health en Training).
- Watch-menu: "Resume workout" in plaats van "Start workout" zolang er een workout loopt.
- UI-test: start → terug naar Today → kaart zichtbaar → andere tab → balk zichtbaar →
  Resume opent dezelfde workout → Finish → kaart en balk weg.

## 3. Nette melding bij een dubbele/al lopende workout
Nu verschijnt bij het starten van een tweede workout de ruwe database-/serverfout. Vervang dat:
- Vang deze fout af op één plek (bijv. een error-mapper in de API-laag) en herken hem aan de
  code, niet aan de tekst (bijv. Postgres 23505 unique violation, HTTP 409, of de foutcode
  van Progressa; meld welke het is).
- Toon in plaats daarvan een sheet:
  Titel: "A workout is already in progress"
  Tekst: "<naam> started at <tijd>. Finish or discard it before starting a new one."
  Knoppen: "Resume workout" (primair) · "Finish it now" · "Discard it" (destructief, met
  bevestiging) · "Cancel".
- Beter nog: check vóór het starten of er al een workout loopt (lokaal en in Progressa) en
  toon dan direct deze sheet, zodat de fout niet eens optreedt.
- Algemene regel: nergens in de app ruwe database- of serverteksten tonen. Elke fout krijgt
  een gebruikerstekst; de technische details gaan naar de log.
- Unit test voor de error-mapper (23505/409 → "already in progress"); UI-test voor de sheet.

## 4. Slaap toont "–", recovery en Body Battery 0%
Controleer op de iPhone (Health › Today) én op de Watch:
- HealthKit-leesrechten voor sleepAnalysis, HRV, rusthartslag en ademhaling, ook voor het
  Watch-target (dat vraagt eigen toestemming).
- Het tijdvenster van de slaap-query: slaap loopt over middernacht, dus zoek bijvoorbeeld van
  gisteren 18:00 tot vandaag 14:00, en tel alleen de slaapfasen (asleep/core/deep/REM), niet
  "in bed".
- Of recovery en Body Battery 0% tonen omdat de invoer ontbreekt. "Geen data" mag nooit
  als 0 worden weergegeven: toon "–" met "Not enough data yet" en een tik naar de uitleg
  (welke data ontbreekt, bijv. "No sleep data from last night").
- Op de Watch: komen de waarden van de iPhone (WatchConnectivity/app group) of berekent de
  watch zelf? Meld het, en zorg dat de watch dezelfde waarde toont als de iPhone.
- Unit tests voor de slaap-query met data over middernacht, en voor recovery/Body Battery
  met ontbrekende invoer (moet "geen data" geven, geen 0).
Als 0% wél klopt volgens de berekening: meld dan op basis van welke waarden, zodat ik dat kan
controleren.

## Testen en rapportage (verplicht)
- Volledige testsuite groen; nieuwe tests eerst rood, daarna groen.
- Handmatig op een echt device: workout starten en afronden in Quantivita, daarna Progressa
  openen (afgerond, met screenshot) en direct een nieuwe workout starten.
- Per probleem: oorzaak met bewijs, de fix, gewijzigde bestanden en de testresultaten.
Meld niets als opgelost zonder bewijs.
