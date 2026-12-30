# De Apple Watch-app van Progressa

Target `ProgressaWatch` (`com.bryandijkh.progressa.watchkitapp`, watchOS 10), meegeleverd in de iPhone-app.
Het project wordt bijgewerkt met `ruby ProgressaNative/Scripts/configure_watch_app.rb`.

## Wie doet wat

- **De telefoon is de baas over de training.** Hij publiceert één `PhoneState`: de training, de sets, de rust, de planning, de instellingen en wat hij al verwerkt heeft.
- **Het horloge bewaart elke handeling** als `WatchEvent` met een eigen id, tot de telefoon dat id als verwerkt noemt. De telefoon verwerkt elk id één keer, op volgorde. Een set krijgt zijn id op het horloge, dus opnieuw sturen kan niets verdubbelen.
- Beide kanten bewaren hun lijst op schijf. Een herstart of een verbroken verbinding verliest niets.
- Hartslag, afstand en tijd tijdens de training (`WatchLive`) zijn vluchtig: een gemist bericht maakt niet uit.

| Bestand | Rol |
| --- | --- |
| `Shared/WatchLink/WatchLinkModels.swift` | Wat er over de lijn gaat |
| `Shared/WatchLink/WatchTransport.swift` | WatchConnectivity |
| `Shared/WatchLink/WatchSessionModel.swift` | De kant van het horloge, zonder sensoren (dus testbaar op de iPhone) |
| `ProgressaWatch/WatchHealthRecorder.swift` | Sensoren en de ene training in Apple Gezondheid |
| `ProgressaNative/Workout/PhoneWatchLink.swift` | De kant van de telefoon |

## Eén training in Apple Gezondheid

De opname van het horloge draagt het Progressa-id (`HKMetadataKeyExternalUUID`) en `com.progressa.recordedBy = watch`.

- Meet het horloge mee, dan schrijft de telefoon niets en koppelt hij die opname.
- Meldt het horloge zich een uur na het einde nog niet, dan schrijft de telefoon zelf. Komt de opname later alsnog, dan vervangt die het exemplaar van de telefoon.
- De telefoon verwijdert nooit een opname van het horloge als "zijn eigen" exemplaar.
- Neemt een andere app (zoals Quantivita) de meting over, dan gooit Progressa zijn krachtopname weg. De bestaande regel koppelt dan de andere opname als die minstens de helft van de training dekt.
- Bij een buitentraining van de telefoon telt de opname van het horloge als die minstens 90% dekt. Anders bewaart de telefoon zijn eigen opname en verwijdert het horloge de zijne.
- Gooi je op de telefoon een buitentraining weg, dan verdwijnt ook de opname van het horloge.
- Stopt iOS de telefoon-app tijdens een buitentraining, dan neemt het horloge die training over. Je rondt hem daar af en hij komt daarna in Progressa.

## Bekijken zonder horloge

- Horloge: startargument `--watch-preview`, met `--strength`, `--run`, `--passive` of `--summary`.
- Beide apps samen in gekoppelde simulators: iPhone met `--live-preview --watch`, horloge zonder argumenten. De gegevens zijn verzonnen en er gaat niets naar een server.
