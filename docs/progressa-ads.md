# Advertenties in de Progressa-app

Banners van Google AdMob voor gebruikers zonder Pro, op vier van de vijf plekken van app 1.6.2:

| Plek | Scherm |
|---|---|
| `settings.exercises.top` | My exercises, bovenaan |
| `settings.appearance.top` | Appearance, tussen Theme en Accent colour |
| `stats.below_progress` | Stats, onder Overview |
| `stats.progress.detail` | Strength progress, onder de grafiek |

`settings.units.top` is niet overgenomen: de app heeft geen apart Units-scherm meer. De keuze staat nu tussen de
persoonlijke gegevens in Profile & account, en daar hoort geen advertentie.

De ids staan in `Models/AdModels.swift`; alleen het app-id moet van Google in `Info.plist`.

## Wanneer wel en niet

1. Alleen als de server heeft bevestigd dat iemand geen Pro heeft (`SubscriptionModel.isKnownFree`). Laadt de status nog, of is de server niet bereikbaar: geen advertentie en geen verzoek aan Google.
2. Niet zolang er een training loopt.
3. Eerst toestemming (Google User Messaging Platform), dan pas de SDK starten en een advertentie vragen. De vraag komt dus bij het eerste scherm met een advertentieplek, niet bij het openen van de app.
4. De kaart verschijnt pas als er een advertentie is. Anders staat er niets, ook geen lege ruimte.

Na "Do not consent" mag de app van Google nog wel vragen; Google levert dan hooguit beperkte advertenties.
Me > Legal > Ad choices wijzigt de keuze. De knop staat er alleen waar de wet dat vraagt.

## Echte of testadvertenties

Apple ondertekent waar de app vandaan komt (`AppTransaction.environment`, StoreKit):

- `production` = App Store: echte advertenties.
- `sandbox` = TestFlight **en App Review**, `xcode` = vanuit Xcode: Google's testbanner.
- Debug-builds en de simulator: altijd de testbanner, zonder te vragen.
- Geen geldig antwoord van Apple: geen advertentie.

## Privacy

- `publisherPrivacyPersonalizationState = .disabled`: nooit gepersonaliseerd, ook niet na toestemming.
- Geen App Tracking Transparency, dus het reclame-id (IDFA) bestaat voor de app uit nullen.
- Google's "publisher first-party ID", locatie en crashrapporten van de SDK staan uit. Hoogste inhoudsklasse: PG (de app is 12+).
- De code geeft Google niets over de gebruiker mee: geen account, naam, e-mail, gezondheid, training of zoekwoorden.
- `GADDelayInitialization` in `Info.plist`: zonder deze sleutel zoekt de SDK bij elke start `www.google.com` op, ook bij Pro. De sleutel staat niet in Google's documentatie. Controleer dit dus bij elke nieuwe versie van de SDK.
- `PrivacyInfo.xcprivacy` van de app is niet gewijzigd. Google levert eigen manifesten mee, en volgens Apple hoeft de app die gegevens niet te herhalen ("doesn't need to cover data collected by third-party SDKs", [bron](https://developer.apple.com/documentation/bundleresources/describing-data-use-in-privacy-manifests)). App Privacy in App Store Connect moet ze wel noemen.
- Google's manifest zet het apparaat-id op "tracking". Dat geldt voor het ruimste gebruik van de SDK. Zie de PR voor de afweging rond ATT.

## Bijwerken en proberen

- De twee pakketten staan vast op 13.13.0 en 3.1.0 in `Scripts/add_ads_files.rb`; dat script zet ze ook in het project.
- `--ads-eea` doet alsof je in de EU bent, `--ads-reset` vergeet de keuze (alleen debug).
- `--ads-placeholder` toont een grijs vlak in plaats van een advertentie, voor een netwerk dat advertenties blokkeert. Samen met `--analysis-preview <stats|strength|exercises|appearance>`.
- Zonder gepubliceerd toestemmingsbericht in AdMob geeft Google "no form(s) configured" en toont de app niets.
