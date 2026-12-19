# Onderzoek UI/UX: grafieken en data-analyse (19 december 2026)

Volledig rapport met bronnen: https://claude.ai/artifact/2S9WGHdNW5CUFK35ah1CUR

## Belangrijkste bevindingen in de app

- Herstel en Body Battery gebruiken een gesimuleerde baseline (`BaselineScorer.fromToday`), dus HRV en
  rustpols tellen nauwelijks mee. Stress staat vast op 14.
- Het normaalbereik in hart-trends is P10–P90 van de zichtbare periode, en beweegt dus mee met de weergave.
- Progress Index heeft geen enkele grafiek; e1RM wordt wel berekend.
- Workoutgrafieken staan los van elkaar, zonder gedeelde tijd-as of scrubben.
- Ademhaling, SpO2 en temperatuur tonen alleen de laatste waarde.
- Geen slaapscherm en geen trainingsbelasting-overzicht.
- Sterk: de doorklikstructuur Trend → Dag → Uur, native `chartXSelection`, eerlijke "Not enough data".

## Patronen van andere apps

- Apple Health/Fitness: Training Load (7 d vs 28 d, vijf labels), Vitals tegen persoonlijk bereik.
- Garmin: HRV Status (7-daags gemiddelde in een baseline-band), Training Load Focus.
- Oura: baseline-bereik bij elk getal, bijdragers uitklapbaar.
- Strava, Intervals.icu, TrainingPeaks: fitness/vermoeidheid/vorm met annotaties.
- Athlytic: zichtbare teller van baseline-dagen. Bevel en Hevy: e1RM en sets per spiergroep.
- Whoop krijgt kritiek op een nerveuze, harde 0–100-score; banden en labels werken beter.

## Methoden

- Baselines: ln(HRV), 7-daags gemiddelde, 60 dagen gemiddelde ± 0,5 × CV (AIS-richtlijn).
- Belasting: TRIMP/hrTSS, vermogens-TSS, sessie-RPE × duur voor kracht. CTL 42 d, ATL 7 d.
- ACWR alleen als context, nooit als blessurerisico (wetenschappelijk omstreden).
- e1RM met Epley, alleen sets tot 10 reps. Aerobic decoupling alleen bij steady ≥ 20 min.

## Roadmap

| Fase | Onderdeel |
| --- | --- |
| 1 | Echte baselines, grafiekcomponenten, Body Battery-bijdragers, gewicht-trendlijn, Trends-tegels, krachtprogressie (deze handoff) |
| 2 | Gekoppelde workoutgrafieken en interactieve splits |
| 3 | Trainingsbelasting-scherm, slaapscherm, tempo/vermogenscurve en EF-trend |
| 4 | Week- en maandrapport om te delen |
