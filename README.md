# Nicktee Umbrel Community Store

Community apps for umbrelOS. They install next to the official Umbrel apps without replacing them: every app here has its own ID, ports and data.

| App | What it is |
| --- | --- |
| **Magnitude + Pi** | Local models in Magnitude, used from Pi through a private T3 Code environment |
| **rbitcoin** | A Bitcoin full node written in Rust, with Electrum and Esplora built in. Can stand in for Bitcoin Node and Electrs |
| **Bitcoin Core 29.6** | Bitcoin Core 29.5 with later bug and security fixes backported. Can stand in for Bitcoin Node |
| **Bitcoin Node (29.6)** | Umbrel's Bitcoin Node app 1.5.0 with Bitcoin Core 29.6 added to its version picker |
| **LND (rbitcoin)** | Umbrel's Lightning Node app (LND and its web interface) for any of the Bitcoin node apps, including rbitcoin |
| **Spaces** | spaced, the Spaces daemon, with a registrar dashboard for names like @example on Bitcoin |
| **Pangolin** | Self-hosted tunnelled reverse proxy with sign-in, on your own domain |
| **Pangolin Site** | Connects an Umbrel to a Pangolin server you run, usually on a VPS |

None of these are official releases from Umbrel or the upstream projects. The 29.6 builds in particular are not Bitcoin Core releases: Bitcoin Core ended support for version 29 with 29.5. They identify themselves to other nodes as `/Satoshi:29.6.0(nicktee)/`. The Bitcoin apps other than rbitcoin carry rbitcoin's mark to group them, but the rbitcoin project doesn't make or endorse them.

Each image lists what it contains, with licenses and sources, in `/usr/share/licenses/<image>/NOTICE`. **Bitcoin Node (29.6)** contains Umbrel's Bitcoin Node app, which is licensed under the [PolyForm Noncommercial License 1.0.0](https://polyformproject.org/licenses/noncommercial/1.0.0), so it may be used for noncommercial purposes only.

## Install from the Umbrel App Store

Open **Community App Stores** in the Umbrel App Store, add the following repository URL, then install apps from **Nicktee**.

```text
https://github.com/ntheile/nicktee-umbrel-community-store
```

## Bitcoin apps

**rbitcoin**, **Bitcoin Core 29.6** and **Bitcoin Node (29.6)** each implement Umbrel's Bitcoin Node app, so apps that need a Bitcoin node can use one of them instead. rbitcoin also stands in for Electrs. When you install an app that needs Bitcoin, umbrelOS asks which node app to use, and you can change it later in that app's settings.

**Every Bitcoin app starts on regtest**, a private chain on your Umbrel, where you mine blocks from the app's page. Installing one never starts downloading the blockchain. To run a real node, switch the node app to mainnet on its own page. Mainnet downloads and checks the whole chain: several hundred gigabytes of storage and a few days. Each network keeps its own data, so switching back keeps both.

Apps that depend on a node follow its network when they restart:

- **LND (rbitcoin)** uses the node's ZMQ notifications when the node app has them and polls over RPC otherwise (rbitcoin has no ZMQ). Mainnet has one wallet whatever node app you use. Regtest keeps a separate wallet for each node app, and switching back brings the old one back.
- **Spaces** keeps separate state for each network and node. Mining from the dashboard and subdomains (handles like alice@example) are available on regtest only. Subdomains use placeholder proofs there, which are never valid on mainnet.

LND (rbitcoin) listens on its own ports, so it can run next to Umbrel's Lightning Node app: **9737** for peers, **8280** for REST and **10019** for gRPC.

## Pangolin

**Pangolin** is normally installed on a VPS. On an Umbrel the internet has to reach the Umbrel, which doesn't work behind CGNAT:

| Forward on your router | To this port on the Umbrel |
| --- | --- |
| TCP 443 (dashboard, resources, Let's Encrypt) | 48443 |
| UDP 48820 and 48821 (WireGuard tunnels and clients) | the same ports |
| TCP 8333 and 9735, optional raw TCP resources | 48833 and 49736 |

Point `pangolin.<your domain>` and `*.<your domain>` at your public IP address, then set the domain and certificates on the app's page.

### Optional integrations

The app's page has an **Integrations** section. Everything in it is off until you turn it on: save, then restart the app from the Umbrel home screen. The first start after that downloads what you chose and takes longer. Badger, which connects Traefik to Pangolin's sign-in, is always on.

| Integration | What the app adds | What you need | How it is applied |
| --- | --- | --- | --- |
| [Middleware Manager](https://github.com/hhftechnology/middleware-manager) | Its web interface, opened from the app's page | An admin token you choose | You attach middlewares to single resources in it |
| [CrowdSec](https://docs.crowdsec.net) | The engine, Traefik's access log and the bouncer plugin | A bouncer key you choose | Everything, or resources you pick |
| Geo-blocking, Pangolin's own | A country database for Pangolin | `GeoLite2-Country.mmdb` from a free MaxMind account | Country rules on each resource, in Pangolin's dashboard |
| [GeoBlock](https://github.com/PascalMinder/geoblock) plugin | The plugin | Country codes | Everything, or resources you pick |
| [Fail2Ban](https://github.com/tomMoulard/fail2ban) | The plugin, with bans kept across restarts | Nothing | Everything, or resources you pick |
| [ModSecurity](https://github.com/coreruleset/modsecurity-crs-docker) | The firewall with the OWASP Core Rule Set, and the plugin | Middleware Manager | `modsecurity@file` on resources you pick |
| [OIDC Authentication](https://github.com/sevensolutions/traefik-oidc-auth) | The plugin | Middleware Manager, a client at your identity provider, and a session secret of exactly 32 characters | `oidc@file` on resources you pick |
| [Souin](https://github.com/darkweak/souin) | The plugin, with an in-memory cache | Middleware Manager | `souin@file` on public resources you pick |
| [Sablier](https://github.com/sablierapp/sablier) | The service and the plugin | Middleware Manager and the names of containers on this Umbrel | `sablier-<group>@file` on resources you pick |

"Resources you pick" always means attaching the middleware in Middleware Manager, so that needs to be on as well. The app never makes up a key or token: enter your own, for example from a password manager.

Before you turn them on:

- **If resources stop answering after a restart**, a plugin probably couldn't be downloaded. Traefik then turns off every plugin, Badger included. Turn the integration off on the app's page and restart.
- **Detach before you turn off.** If an integration is still attached to a resource in Middleware Manager when you turn it off, that resource answers with error 404. Detach it there first, or turn it back on and restart. Turning off Middleware Manager itself removes everything attached in it.
- **Choose one kind of geo-blocking.** Pangolin's own rules look countries up on your Umbrel and are usually the better choice. The GeoBlock plugin sends each new visitor's IP address to get.geojs.io, and blocks visitors whose country it can't find out. The app won't turn on the plugin while Pangolin has country rules enabled.
- **Site connectors are visitors too.** GeoBlock on everything also blocks connectors in countries you don't allow.
- **CrowdSec can ban eager but harmless visitors.** To lift a ban, run `sudo docker exec nicktee-pangolin_crowdsec_1 cscli decisions delete --ip <address>` on the Umbrel. The CrowdSec community network is off unless you choose it.
- **Middlewares from Middleware Manager run before Pangolin's sign-in.** A cache can therefore answer before Pangolin checks who is asking: use Souin only on resources without sign-in or access rules.
- **Pangolin has identity providers built in.** Prefer those to OIDC Authentication, unless a resource has Pangolin's sign-in turned off.
- **Sablier gets limited access to Docker**: it can only list, start and stop the containers you enter. It can't reach containers behind a site connector. A container without a health check may answer with error 502 for a moment while it starts.

### Pangolin Site

**Pangolin Site** connects an Umbrel to a Pangolin server. Add a site in the Pangolin dashboard and paste its endpoint, ID and secret into the app. No ports need to be opened on the Umbrel's network.

## Magnitude + Pi

**Magnitude + Pi** opens the native Magnitude web UI from the Umbrel dashboard. Download a local model there, then connect T3 Code to use Pi against that model. Projects, Pi sessions, pairing state and downloaded models persist in the app's data directory. The Pi/T3 container builds from the source in this store on first installation. Supported build architectures are x86-64 and ARM64.

### Start using Magnitude and Pi

Open the app tile. Use the app password shown by Umbrel as the Magnitude network key when prompted. Download a model and give it at least **32K context** for T3 sessions. T3's tool definitions used about 20K tokens in our development setup. Pi discovers the installed models at startup. Use the T3 model picker to change models and start a new session after downloading additional models.

The package requests Umbrel's **GPU** permission. Use an umbrelOS release that supports GPU acceleration and a supported device and driver. On the node, run `sudo docker exec nicktee-magnitude-pi_engine_1 magnitude hardware` to check the selected device and visible RAM. During a prompt, check GPU use in Umbrel's Live Usage. The app sets no container memory cap. A virtualized node still shares the RAM and devices available to its VM.

### Remote access with Tailscale

| Service | Listener on the node |
| --- | --- |
| Magnitude through the Umbrel app gateway | Port 10101 |
| T3 Code server | 127.0.0.1:18775 |
| Magnitude UI and inference API | 127.0.0.1:18776 |

With Tailscale running on the **node** and access to its host loopback, choose two free HTTPS ports. Run the following on the node to enable private tailnet access and create a ten-minute T3 pairing link.

```sh
tailscale serve --bg --https=8462 http://127.0.0.1:18775
tailscale serve --bg --https=8463 http://127.0.0.1:18776
name=$(tailscale status --json | jq -r '.Self.DNSName | rtrimstr(".")')
sudo docker exec nicktee-magnitude-pi_agent_1 t3 auth pairing create \
  --base-url "https://${name}:8462" --ttl 10m --json | jq -r '.pairUrl'
```

Open the pairing link on the device you want to authorize. The Magnitude API is available at `https://YOUR-NODE:8463/inference/v1` with the app password as a bearer key. Each Umbrel installation derives its own key.

[Magnitude Docker guide](https://docs.magnitude.dev/installation/docker) · [Pi integration](https://docs.magnitude.dev/integrations/pi) · [Umbrel GPU support](https://umbrel.com/support/advanced/gpu-acceleration)

## Optional local catalog mirror

Umbrel fetches community catalogs over HTTP(S). The included catalog service serves a read-only snapshot on the Umbrel node's loopback interface. Use this option to control when the node receives catalog updates.

1. On your computer, clone the repository and copy the tracked files to your Umbrel over SSH. Replace `umbrel@umbrel.local` with your node's SSH address.

   ```sh
   git clone https://github.com/ntheile/nicktee-umbrel-community-store.git
   cd nicktee-umbrel-community-store
   git archive HEAD | ssh umbrel@umbrel.local 'mkdir -p ~/nicktee-community-store && tar -xf - -C ~/nicktee-community-store'
   ```

2. In an SSH session on that Umbrel, start the catalog.

   ```sh
   cd ~/nicktee-community-store
   sudo docker compose -f private-store/compose.yml up -d --build
   git ls-remote http://127.0.0.1:19781/cgi-bin/git/nicktee.git HEAD
   ```

3. In the Umbrel App Store, open **Community App Stores**, add the URL below and install apps from **Nicktee**. The loopback address is evaluated by the Umbrel node.

   ```text
   http://127.0.0.1:19781/cgi-bin/git/nicktee.git
   ```

For updates, pull the new commit on your computer and repeat the archive transfer and Compose command. Refresh the store in Umbrel and apply any offered app update. Keep the catalog service running so Umbrel can check it. A fresh install downloads its container images from their registries, and Magnitude + Pi also downloads its T3 release and Pi dependencies.

## Maintaining the store

[CONVENTIONS.md](CONVENTIONS.md) lists each app's ID, ports and IP range and how the apps are packaged. The scripts in `scripts/`:

| Script | What it does |
| --- | --- |
| `dev-install.sh <app id> [--update]` | Builds the app's images on this machine and installs the app on a local umbrel-dev instance. Nothing is pushed |
| `build-image.sh --dev\|--publish <image>` | Builds one image from `images/<image>` for the dev instance, or for amd64 and arm64 and pushes it |
| `release.sh` | Publishes changed images, pins and commits them, checks they are public and pushes the store to GitHub |
| `publish.sh [image...]` | Publishes images and pins the apps' compose files to the pushed digests |
| `check-sensitive.sh [--images]` | Searches the files git would publish for personal paths, private addresses, emails, keys and passwords |

### Publishing

The apps that use an image from `images/` refer to `ghcr.io/ntheile/<image>`. They can't be installed from this store until those images are pushed and pinned.

1. Bump `images/<image>/VERSION` and the app's `umbrel-app.yml` version for anything that changed, and commit.
2. Set the sources the Bitcoin Core 29.6 builds need. Neither branch is public, and only the pinned commits are read, through `git archive`:

   ```sh
   export BITCOIN_BACKPORTS_SRC=/path/to/bitcoin        # holds the pinned 29.x-backports commit
   export UMBREL_BITCOIN_SRC=/path/to/umbrel-bitcoin    # holds the pinned bitcoin-core-29.6 commit
   ```

3. Run `scripts/release.sh`, with `GHCR_TOKEN_FILE` pointing at a file that holds a GitHub token with `write:packages` unless you are already logged in to ghcr.io. It builds every changed image for linux/amd64 and linux/arm64, pushes it, pins the compose files to the pushed digests, runs `scripts/check-sensitive.sh`, commits the pins and pushes to GitHub.
4. The first time an image is published, GitHub makes its package private, and there is no API to change that. The script stops and lists the package settings pages: choose **Change visibility → Public** on each, then run it again. It skips the images that are already published.
