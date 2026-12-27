# Packaging conventions

How the apps in this store are put together, so they install next to the official Umbrel apps and next to each other without clashing.

## Layout

| Path | What it holds |
| --- | --- |
| `<app id>/` | The app folder Umbrel installs: `umbrel-app.yml`, `docker-compose.yml`, `exports.sh`, `hooks/`, empty `data/` folders with `.gitkeep` |
| `images/<image>/` | Source of an image this store publishes: `Dockerfile`, `VERSION` (the published tag), optional `prepare-context.sh` |
| `icons/` | App icons as SVG. Each manifest embeds its icon as a `data:` URI, so nothing has to be hosted |
| `scripts/` | Build, dev install, publish and sensitive-data check |
| `private-store/` | Optional read-only mirror of the catalog for a node that should not pull from GitHub |

## IDs, addresses and ports

Every app ID starts with `nicktee-`. Static IPs come from `10.21.24.0/24`, which no official app uses, in blocks of ten per app.

| App | ID | Dashboard port | IPs | Ports published on the device |
| --- | --- | --- | --- | --- |
| rbitcoin | `nicktee-rbitcoin` | 2150 | 10.21.24.10–19 | none |
| Bitcoin Core 29.6 | `nicktee-bitcoin-core-backports` | 2151 | 10.21.24.20–29 | none |
| Bitcoin Node (29.6) | `nicktee-bitcoin-node` | 2152 | 10.21.24.30–39 | none |
| LND (rbitcoin) | `nicktee-lightning` | 2153 | 10.21.24.40–49 | 9737/tcp (P2P), 8280/tcp (REST), 10019/tcp (gRPC) |
| Spaces | `nicktee-spaces` | 2154 | 10.21.24.50–59 | none |
| Pangolin | `nicktee-pangolin` | 2155 | 10.21.24.60–69 | 48443/tcp, 48820/udp, 48821/udp, 48833/tcp, 49736/tcp |
| Pangolin Site | `nicktee-pangolin-site` | 2156 | 10.21.24.70–79 | none |

Ports published on the device must not collide with official apps. The official Bitcoin Node and Lightning Node apps publish 8332, 8333, 9735, 8080 and 10009, so the copies here use other ports or none.

Exports are namespaced by app (`APP_NICKTEE_RBITCOIN_*` and so on). An app that `implements` an official one also exports that app's variables (`APP_BITCOIN_*`, `APP_ELECTRS_*`, `APP_LIGHTNING_*`). umbrelOS sources only the exports of the dependencies an app actually uses, so these never override the official apps' values.

## Bitcoin networks

The Bitcoin node apps support regtest and mainnet and start on **regtest**, so installing one never starts a multi-hundred-gigabyte sync by surprise. The network is changed on the app's own page and stored in its data folder; each network keeps its own data directory. `exports.sh` reads the saved network, so apps that depend on the node follow it after they restart.

Apps that depend on a Bitcoin node (Lightning Node, Spaces) take the network from `APP_BITCOIN_NETWORK` and keep separate state for each network.

## Optional services

Pangolin's integrations are Compose services with a profile each. `exports.sh` sets `COMPOSE_PROFILES` from the services the saved settings ask for, so services that are off are neither downloaded nor started. When the app stops or is uninstalled it selects every profile, so a service that was just turned off is removed too. With every integration off, the start script leaves Pangolin's and Traefik's configuration exactly as it was before integrations existed.

Traefik plugins are pinned by version in `images/nicktee-pangolin-helper/integrations.js`, and services by digest in the compose file. Check a new plugin version against the pinned Traefik: one plugin that doesn't load turns off all of them, including the one that enforces Pangolin's sign-in.

Only `docker-gate.js` gets the Docker socket, and only while Sablier is on. Sablier reaches Docker through it, and it allows only listing, inspecting, starting and stopping the containers entered on the app's page.

## Images

Images are built from source in their Dockerfile, for linux/amd64 and linux/arm64, and published to `ghcr.io/ntheile/<image>`. Compose files refer to them as `ghcr.io/ntheile/<image>:<version>@sha256:<digest>`; `scripts/publish.sh` writes the digest after pushing. Images from other publishers are pinned by digest too.

Nothing in an image or app folder may depend on files from the machine that built it: no paths from a home directory, no local registries, no build-machine binaries copied in.

Every image carries `/usr/share/licenses/<image>/`: a `NOTICE` that lists what the image redistributes, its version, license and source, and the license texts of those components. The texts come from the pinned source where the build has it (Bitcoin Core's `COPYING`, umbrel-bitcoin's `LICENSE.md`, the Spaces repositories) and are kept in `images/<image>/licenses/` otherwise. The `org.opencontainers.image.licenses` label gives the same licenses as SPDX IDs. Bitcoin Node (29.6) contains Umbrel's Bitcoin Node app, which is under the PolyForm Noncommercial License 1.0.0, so that app may be used for noncommercial purposes only.

The 29.6 builds start bitcoind with `-uacomment=nicktee`, so peers see `/Satoshi:29.6.0(nicktee)/` and can tell them from an official Bitcoin Core release.

## Branding

The Bitcoin apps use the rbitcoin mark (from rbitcoin.org) on a dark tile, with a small orange badge that tells them apart. The mark is rbitcoin's and is used without a stated license, so every app here that is not rbitcoin itself says in its description that it is not made or endorsed by the rbitcoin project. Pangolin keeps its own mark.
