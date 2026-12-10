# Nicktee Umbrel Community Store

**Magnitude + Pi** opens the native Magnitude web UI from the Umbrel dashboard. Download a local model there, then connect T3 Code to use Pi against that model. Projects, Pi sessions, pairing state and downloaded models persist in the app's data directory. The Pi/T3 container builds from the source in this store on first installation. Supported build architectures are x86-64 and ARM64.

## Install from the Umbrel App Store

Open **Community App Stores** in the Umbrel App Store, add the following repository URL, then choose **Nicktee → Magnitude + Pi → Install**.

```text
https://github.com/ntheile/nicktee-umbrel-community-store
```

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

3. In the Umbrel App Store, open **Community App Stores**, add the URL below and install **Magnitude + Pi** from **Nicktee**. The loopback address is evaluated by the Umbrel node.

   ```text
   http://127.0.0.1:19781/cgi-bin/git/nicktee.git
   ```

For updates, pull the new commit on your computer and repeat the archive transfer and Compose command. Refresh the store in Umbrel and apply any offered app update. Keep the catalog service running so Umbrel can check it. A fresh install downloads its container images, T3 release and Pi dependencies from their upstreams.

## Start using Magnitude and Pi

Open the app tile. Use the app password shown by Umbrel as the Magnitude network key when prompted. Download a model and give it at least **32K context** for T3 sessions. T3's tool definitions used about 20K tokens in our development setup. Pi discovers the installed models at startup. Use the T3 model picker to change models and start a new session after downloading additional models.

The package requests Umbrel's **GPU** permission. Use an umbrelOS release that supports GPU acceleration and a supported device and driver. On the node, run `sudo docker exec nicktee-magnitude-pi_engine_1 magnitude hardware` to check the selected device and visible RAM. During a prompt, check GPU use in Umbrel's Live Usage. The app sets no container memory cap. A virtualized node still shares the RAM and devices available to its VM.

## Remote access with Tailscale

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
