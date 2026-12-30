# Progressa Pro in de iPhone-app

Gratis blijft alles behalve: krachtverloop ouder dan 3 maanden, de Progress Index, sets en volume per spiergroep, en plateaus.
Zonder Pro zijn er ook advertenties, zie `docs/progressa-ads.md`.
De lijst staat in `ProFeature` (`Models/SubscriptionModels.swift`); een onderdeel afschermen doe je met `ProGate`.

## Wie heeft Pro

De server beslist (`/api/progressa/subscription`), ook voor Pro zonder aankoop. `SubscriptionModel` vraagt het bij het starten,
bij elke terugkeer in de app, op het Pro-scherm en na elke aankoop.

- Een aankoop draagt het Supabase-id van de gebruiker (`appAccountToken`) en wordt pas afgerond na 200, 400 of 409. Anders blijft hij staan en gaat hij de volgende keer opnieuw.
- Een aankoop met het id van een ander wordt niet verstuurd en niet afgerond: hij wacht tot die persoon inlogt.
- Aankopen uit versie 1.6.2 hebben geen id. Wie ze het eerst aanbiedt, krijgt ze.
- Is de server niet bereikbaar, dan telt een lopende aankoop van deze gebruiker op deze telefoon. Anders telt het laatste antwoord: tot de einddatum, en een week langer als het abonnement verlengt.
- Wacht een aankoop op toestemming, dan staat dat er een dag. Een weigering meldt Apple niet.

## Plateau

Gebruikt het geschatte 1RM van de beste set tot 10 herhalingen per training. Een oefening staat stil als:

1. er in de laatste 6 weken minstens 4 zulke trainingen waren, de laatste hooguit 3 weken geleden;
2. geen daarvan meer dan 1% boven het beste van de 12 weken daarvoor kwam;
3. de trendlijn over die 6 weken minder dan 2% stijgt (terugkomen na een pauze is geen plateau).

Zie `Models/StrengthPlateauMath.swift`.

## Proberen zonder App Store

- Xcode (schema `ProgressaNative`) gebruikt `Configuration/ProgressaPro.storekit`. Zulke aankopen keurt de server altijd af; voor een echte proef is TestFlight met een sandbox-account nodig.
- Schermen met voorbeelddata: `--pro-preview <free|yearly|ending|manual|waiting|other|offline|noprices|me|mefree|locked>` en `--analysis-preview strength --pro`.
- Nieuwe bestanden toevoegen aan het project: `ruby ProgressaNative/Scripts/add_pro_files.rb`.
