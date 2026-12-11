Nieuwe feature: buitenactiviteiten (hardlopen, fietsen, wandelen, en andere outdoor-types)
met GPS-kaart, in de Quantivita-stijl. Design: screens/RunDetail.dc.html (35),
RideDetail.dc.html (36) en LiveOutdoor.dc.html (37). Lees ze als visuele spec; de kaart in
de mockups is een illustratie: gebruik MapKit (SwiftUI Map) in de echte app.

## Werkwijze
- Nieuwe branch: `feature/outdoor-gps`.
- Begin met een plan (datamodel, bronnen van route-data, rechten, randgevallen, testplan) en
  wacht op mijn akkoord. Liever een vraag vooraf dan een aanname.

## 1. Detail van een buitenactiviteit (scherm 35 run, 36 ride)
- Kaart bovenaan, edge-to-edge, ~330 pt hoog, met de route als lijn in indigo (#3F4FD1, wit
  randje), groene startstip, donkere eindstip (bij een rondje alleen start), en km-markers
  (run: elke km, ride: elke 5 km) als kleine witte bolletjes met nummer. Rustige kaartstijl
  (gedempte kleuren, geen POI-overload): MapKit met .mapStyle(.standard(emphasis: .muted,
  pointsOfInterest: .excludingAll)). Knoppen op de kaart: terug (links) en volledig scherm
  (rechts), 44×44, wit met schaduw.
- Daaronder een paneel dat over de kaart heen schuift (afgeronde bovenhoeken): datum · tijd ·
  bron, titel (bewerkbaar), stats-grid 3×2:
  run: afstand, tijd, gem. tempo (/km), gem. hartslag, hoogtemeters, kcal;
  ride: afstand, tijd, gem. snelheid (km/h), gem. hartslag, hoogtemeters, kcal.
- Grafiek: run = tempo + hartslag per km; ride = snelheid + hoogte per 5 min (Swift Charts).
- Splits: run per km (tempo, balk relatief aan snelste, hartslag; snelste gemarkeerd, eerste 5
  zichtbaar + "Show all"); ride per 5 km (km/h) + max snelheid.
- Hartslagzones (Z1–Z5) als gestapelde balk met minuten per zone; zones op basis van de
  max-hartslag uit het profiel (instelbaar in You).
- Wandelen en andere outdoor-types gebruiken hetzelfde scherm met passende stats
  (bijv. wandelen: afstand, tijd, tempo, stappen, kcal, hoogte).
- Onderaan alleen "Merge with previous or next activity" (opent het Merge Center).
  Geen Strava-knoppen.

## 2. Bronnen van route-data
- Workouts uit Apple Health: lees de route met HKWorkoutRouteQuery (HKWorkoutRoute) en
  hartslag/snelheid/afstand-samples voor de grafieken en splits. Splits zelf berekenen uit de
  route/afstand-samples als Health ze niet levert.
- Workouts die Quantivita zelf opneemt (punt 3): route opslaan met HKWorkoutRouteBuilder bij
  de HKWorkout, zodat ze ook in Apple Fitness met kaart verschijnen.
- Geen route beschikbaar (indoor, geen GPS): het scherm toont geen kaart maar begint met de
  stats; geen lege kaart.
- Route-data cachen voor snelle weergave in de log; de kaart pas renderen als het scherm open is.

## 3. Live buitenactiviteit opnemen (scherm 37)
- Start via Training › Start (en op de Watch via Start › Run/Ride/Walk): kies het type.
- iPhone-scherm tijdens de activiteit: kaart boven met de afgelegde route en een blauwe stip
  voor de huidige positie (volgt de gebruiker, knop "recenter"), GPS-indicator (sterk/zwak/
  geen), en een vast paneel onderaan met: type + "Recording on Apple Watch", grote tijd en
  afstand, tempo nu / gem. tempo / hartslag (ride: snelheid nu / gem. snelheid / hartslag), en
  knoppen Lap · Pause · Finish. Pijltje omlaag linksboven minimaliseert (activiteit loopt
  door, Resume-kaart/balk verschijnt).
- Opname: met Apple Watch via de gespiegelde HKWorkoutSession (activityType .running /
  .cycling / .walking, locationType .outdoor) met GPS van de watch; zonder watch op de iPhone
  (HKWorkoutSession + CLLocationManager met allowsBackgroundLocationUpdates en
  activityType .fitness). Background mode "location updates" waar nodig.
- Auto-pause optioneel (instelling), laps opslaan als HKWorkoutEvent.
- Finish → HKWorkout met route in Apple Health/Fitness (bron Quantivita), daarna het
  detailscherm 35/36.
- Rechten: locatie "While Using" met uitleg vooraf ("To draw your route on the map"); geen
  "Always" vragen tenzij nodig voor achtergrondopname, en dan met uitleg.

## 4. Log
- Run/ride/walk-kaarten in de log tonen een kleine kaart-thumbnail (statische snapshot via
  MKMapSnapshotter, gecachet) links of bovenaan de kaart, plus afstand, tijd en tempo/snelheid.

## 5. Testen (verplicht)
- Unit: splits-berekening uit route/afstand-samples (incl. pauzes), tempo/snelheid-formattering
  (7:19 /km, 29,3 km/h), hartslagzones, geen-route-pad.
- Snapshot/UI-test: detail met route, detail zonder route, live-scherm met mock-locaties
  (gesimuleerde GPX-route in de simulator).
- Op echt device (iPhone + Watch): buiten een korte run of rit opnemen → route zichtbaar live
  en in het detail → workout met kaart in Apple Fitness (bron Quantivita) → zichtbaar in de log
  met thumbnail. Ook zonder Watch (iPhone-GPS).
- Een bestaande Apple Watch-run uit Health toont de route en splits correct.
- Volledige testsuite groen.
Rapporteer per scenario geslaagd + hoe getest (met screenshots), en wat je bewust NIET hebt
aangepakt.
