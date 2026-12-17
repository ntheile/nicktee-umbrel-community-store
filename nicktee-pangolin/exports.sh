# The app page, on Umbrel's app network. Pangolin, Gerbil and Traefik are on
# the app's own private network.
export APP_NICKTEE_PANGOLIN_PAGE_IP="10.21.24.60"

# Ports published on the device. umbrelOS owns 80 and 443, and the Bitcoin and
# Lightning apps own 8333 and 9735, so each has a port of its own here. Forward
# 443 on the internet to the HTTPS port; the UDP ports keep their numbers.
export APP_NICKTEE_PANGOLIN_HTTPS_PORT="48443"
export APP_NICKTEE_PANGOLIN_WG_PORT="48820"
export APP_NICKTEE_PANGOLIN_WG_CLIENTS_PORT="48821"
export APP_NICKTEE_PANGOLIN_BITCOIN_P2P_PORT="48833"
export APP_NICKTEE_PANGOLIN_LIGHTNING_P2P_PORT="49736"
