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

# Optional integrations. The app page saves the services they need, one word per
# line, and only those compose profiles are started. While the app is being
# stopped every profile counts, so a service that was just turned off is stopped
# too. Compose reads COMPOSE_PROFILES from the environment.
NICKTEE_PANGOLIN_SERVICES=" $(cat "${EXPORTS_APP_DATA_DIR:-${EXPORTS_APP_DIR}/data}/settings/integrations.enabled" 2> /dev/null | tr -cs 'a-z-' ' ' || true) "
NICKTEE_PANGOLIN_PROFILES=""
for NICKTEE_PANGOLIN_PROFILE in crowdsec middleware-manager modsecurity sablier; do
	case "${NICKTEE_PANGOLIN_SERVICES}" in
		*" ${NICKTEE_PANGOLIN_PROFILE} "*) NICKTEE_PANGOLIN_PROFILES="${NICKTEE_PANGOLIN_PROFILES:+${NICKTEE_PANGOLIN_PROFILES},}${NICKTEE_PANGOLIN_PROFILE}";;
	esac
done
case "${command:-}" in
	stop | force-stop | uninstall) NICKTEE_PANGOLIN_PROFILES="*";;
esac
export COMPOSE_PROFILES="${NICKTEE_PANGOLIN_PROFILES}"

# CrowdSec contacts its community network only when that is chosen
case "${NICKTEE_PANGOLIN_SERVICES}" in
	*" crowdsec-community "*) export APP_NICKTEE_PANGOLIN_CROWDSEC_OFFLINE="false";;
	*) export APP_NICKTEE_PANGOLIN_CROWDSEC_OFFLINE="true";;
esac
