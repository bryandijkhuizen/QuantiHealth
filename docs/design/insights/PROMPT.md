# Insights fase 1: persoonlijke baselines, trends en krachtprogressie

Nieuwe feature voor Quantivita iOS. Achtergrond en onderbouwing staan in `RESEARCH.md` (in deze map).
Design: `screens/` in deze map, ook te zien in het design canvas als rij "Insights" (schermen 47–50):

- `HealthTodayV2.dc.html` (47): Today met Body Battery-uitleg, baseline-status, tegels en "Last night".
- `RecoveryDetail.dc.html` (48): herstel tegenover belasting, HRV- en rustpols-band.
- `TrendsV2.dc.html` (49): Trends met normaalbereik-banden en gewicht-trendlijn.
- `StrengthProgress.dc.html` (50): e1RM-verloop en harde sets per spiergroep.
- Rij "Activity & energy" (schermen 51–57, bijgewerkt 19 dec na PR #110): `StepsDetail`,
  `DistanceDetail`, `ActiveEnergyDetail`, `RestingEnergyDetail`, `TotalEnergyDetail`,
  `ExerciseDetail`, `FlightsDetail` (`.dc.html`). Zie sectie 7.

Lees de schermen als visuele spec: markup en inline styles geven maten, kleuren en teksten.
Alle getallen in de mockups zijn voorbeelddata. App-teksten blijven Engels.

## Werkwijze

- Branch `feature/insights-baselines` vanaf `develop` (zie `docs/git-flow.md` en `docs/ai-agent-runbook.md`).
- Begin met een plan (datamodel, berekeningen, HealthKit-queries, cache, randgevallen, testplan) en wacht op akkoord.
  Liever een vraag vooraf dan een aanname.
- Kleine, losse commits per onderdeel hieronder. Bestaande functionaliteit blijft werken.
- Tests: `bash scripts/test_quantivita_native.sh`. Na codewijzigingen `graphify update .`.

## 1. Echte persoonlijke baselines (belangrijkste onderdeel)

Probleem nu: `DailyScoringEngine.calculate` (`Scoring/ScoringDomain.swift`) gebruikt
`BaselineScorer.fromToday`, dat een gesimuleerde baseline rond de meting van vandaag maakt.
Daardoor wijken HRV en rustpols nooit af en drijft de herstelscore vrijwel alleen op slaap.
Stress staat vast op 14 (`stressScore: Int = 14`).

Bouw een `BaselineEngine` (pure Swift, goed testbaar):

- Input: dagelijkse waarden uit `model.hrvHistory` en `model.restingHeartHistory` (bestaan al),
  plus slaapduur, ademhaling, SpO2 en polstemperatuur (nieuwe history-queries in
  `HealthKitService`, zelfde patroon als `hrvHistory`).
- HRV: rekenen met ln(RMSSD/SDNN zoals HealthKit levert). 7-daags voortschrijdend gemiddelde,
  alleen geldig met minimaal 3 metingen in die 7 dagen.
- Normaalbereik: gemiddelde van de 60 dagen vóór de dag ± 0,5 × variatiecoëfficiënt
  (smallest worthwhile change, AIS-richtlijn). Zelfde aanpak voor rustpols, slaapduur, ademhaling;
  polstemperatuur als afwijking (± °C) van de baseline.
- Status per metriek: `.calibrating(daysCollected, daysNeeded)`, `.withinNormal`, `.above`, `.below`.
  Kalibreren tot 21 dagen data; volledig vanaf 60 dagen (scherm 47 toont "34 / 60 days").
- Vervang `BaselineScorer.fromToday` door deze baselines in `DailyScoringEngine` en `RecoveryScorer`.
  Tijdens kalibratie: score wel tonen, met lagere `confidence`.
- Stress: laat de factor weg zolang er geen echte bron is (in scherm 47 staat
  "Stress: not measured yet, left out"). Geen vaste waarde meer.
- Unit tests: lege historie, minder dan 3 metingen per week, 21 en 60 dagen grens,
  een uitschieter binnen/buiten het bereik, en dat HRV en rustpols nu de herstelscore echt bewegen.

## 2. Herbruikbare grafiekcomponenten (`UI/Components/Charts/`)

Bouw deze één keer en gebruik ze in alle schermen hieronder. Swift Charts, iOS-versie zoals de app nu.

- `RDBaselineBandChart`: `AreaMark(yStart:yEnd:)` voor het normaalbereik, `LineMark` voor het
  7-daags gemiddelde, `PointMark` per dag (hol bij te weinig metingen), optioneel de vorige periode
  als gestreepte grijze lijn. Varianten: tegel (sparkline, geen assen) en groot (assen, scrubben met
  `chartXSelection`, callout met datum en waarde).
- `RDStackedTimeCharts`: twee of meer grafieken onder elkaar op één gedeelde x-as met één gedeelde
  selectie (gebruikt in 48 voor herstel en belasting). Geen dubbele y-assen.
- `RDContributionBars`: plus/min-balken rond een nul-as met label, detailregel en punten (47).
- `RDRangeDot`: horizontale balk met normaalbereik en een stip voor de waarde (47, "Last night").
- `RDStatusChip`: Stable (grijs), Better (teal), Watch (oranje). Alleen gekleurd als de verandering
  buiten de normale schommeling valt.
- Elke grafiek: een kopzin met de conclusie erboven, `accessibilityLabel` met echte waarden,
  en een Audio Graph via `AXChartDescriptor`. Kleur nooit als enige drager: gebruik ook vorm
  (hol/vol, ruit voor PR).

## 3. Today (scherm 47)

- Body Battery-kaart met "Why 58?": de factoren uit `BodyBatteryResult.factors` als
  `RDContributionBars`, met de som onderaan.
- Baseline-status (blauwe kaart) zolang een metriek nog kalibreert; verbergen als alles klaar is.
- Vier tegels (Recovery, Strain, HRV, Resting HR) met band-sparkline en een statusregel;
  tikken opent scherm 48.
- "Last night": HRV, rustpols, ademhaling, polstemperatuur, SpO2 tegen hun normaalbereik.
  Kopzin telt hoeveel er binnen het bereik vallen. Ontbreekt een waarde: rij grijs met "No data".
- Activiteitsgrid onder "Last night" (2 kolommen): Steps, Distance, Active energy, Resting energy,
  Total energy, Exercise, Flights climbed. Elke tegel opent zijn eigen detailscherm (51–57).
- Tabbalk is dicht wit met een dunne rand (0.5 pt, separator-kleur), geen doorschijnende achtergrond.

## 4. Recovery-detail (scherm 48, nieuw)

- Periodekeuze 7D / 30D / 90D.
- Herstel (balken, met normaalbereik als band) en belasting (balken, 0–21) als `RDStackedTimeCharts`.
  Selecteren toont datum, herstel, belasting en aantal workouts.
- Kopzin onder de titel die in één zin samenvat hoe herstel en belasting samenhangen; bereken dit
  (bijv. gemiddeld herstel in de 3 dagen na de zwaarste dag), en laat de zin weg bij te weinig data.
- HRV- en rustpolskaart met `RDBaselineBandChart` (groot); "Details" opent de bestaande `RDHeartTrendScreen`.
- Uitlegkaart "How your normal range works" (tekst uit de mockup).

## 5. Trends (scherm 49)

- Kaart "This month": maximaal 3 metrieken die buiten hun normale schommeling veranderd zijn
  ten opzichte van de vorige periode, met één zin per metriek. Als er niets veranderd is:
  "Everything is within your normal range."
- Zes tegels: HRV, Resting HR, Respiratory rate, Wrist temperature, Oxygen saturation, Sleep,
  elk met band, vorige periode gestreept en een `RDStatusChip`.
- Normaalbereik in `RDHeartTrendScreen` ook via de `BaselineEngine` (nu P10–P90 van de zichtbare
  punten in `HeartAggregation.normalRange`, waardoor de band meebeweegt met de weergave).
- Gewicht: losse wegingen als lichte stippen, 7-daags voortschrijdend gemiddelde als lijn
  (uitbreiding van `WeightChartMath`), trendgewicht en kg per week. Zelfde in `RDWeightHistoryScreen`.

## 6. Strength progress (scherm 50, nieuw, vanuit Progress Index)

- Oefening kiezen (dropdown). Periode 4W / 12W / 6M / 1Y.
- e1RM per sessie = beste set (Epley, al aanwezig als `bestEpley`). Sets boven 10 herhalingen
  tellen niet mee voor de lijn en worden hol en grijs getoond. PR's als ruit. Lineaire trendlijn
  gestreept. Selectie toont datum, gewicht × reps en e1RM.
- Harde sets per spiergroep: per spiergroep 12 kleine weekbalkjes (small multiples), deze week
  gemarkeerd, 4-weeks gemiddelde als stippellijn, en "on track" of het verschil.
  Spiergroep via `primaryMuscleName` uit de oefeningencatalogus (zoals `RDProgressIndexScreen`).
  "Hard set" = werkset met gewicht en reps (geen warming-up); leg de definitie vast in het plan.
- Volume: laatste 4 weken tegen de 4 weken ervoor, plus aantal workouts.

## 7. Activity & energy-detail (schermen 51–57)

Grotendeels al gebouwd in PR #110 via `RDMetricDetailScreen` en `HealthMetric`. Het design
legt vast wat er staat en voegt twee kleine dingen toe:

- Opbouw per scherm: terug naar Today, grote titel, 7D/30D/90D, kaart met "TODAY" + waarde +
  statusregel, staafgrafiek per dag met gestippelde gemiddelde-lijn, kaart Average/Lowest/Highest,
  kaart "About …" met `HealthMetric.explanation`.
- Statusregel voor dagtotalen zegt "so far" zolang de dag loopt (vandaag is nog niet af).
- Geselecteerde staaf (scherm 53): andere staven op 35% dekking, datum + waarde boven de grafiek.
- Nieuw, scherm 55 Total energy: gestapelde staven (resting licht onder, active donker erboven)
  met legenda, plus een kaart "Today's split" met een verhoudingsbalk en twee getallen die naar
  Active energy (53) en Resting energy (54) linken. Haal active en resting los op in plaats van
  alleen `summedByDay`, zodat de stapeling kan.

## Buiten scope (fase 2 en later)

Trainingsbelasting-scherm (CTL/ATL/TSB), gekoppelde workoutgrafieken, slaapscherm, tempo- of
vermogenscurve en week/maandrapport. Zie `RESEARCH.md`. Maak hier nog niets voor.
