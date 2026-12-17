export APP_NICKTEE_RBITCOIN_NODE_IP="10.21.24.10"
export APP_NICKTEE_RBITCOIN_UI_IP="10.21.24.11"

# The same ports on every network, like the Bitcoin Node app, so apps that
# depend on this one need nothing but a restart after a network switch. Nothing
# is published on the device, so they cannot clash with Bitcoin Node's.
export APP_NICKTEE_RBITCOIN_RPC_PORT="8332"
export APP_NICKTEE_RBITCOIN_P2P_PORT="8333"
export APP_NICKTEE_RBITCOIN_ELECTRUM_PORT="50001"
export APP_NICKTEE_RBITCOIN_ESPLORA_PORT="3000"

# The network is chosen on the app's page and saved in data/network. The node
# starts on regtest when nothing (or anything unexpected) is saved.
NICKTEE_RBITCOIN_DATA_ROOT="${EXPORTS_APP_DATA_DIR:-${EXPORTS_APP_DIR}/data}"
NICKTEE_RBITCOIN_NETWORK="$(tr -d '[:space:]' 2> /dev/null < "${NICKTEE_RBITCOIN_DATA_ROOT}/network" || true)"
case "${NICKTEE_RBITCOIN_NETWORK}" in
	mainnet)
		export APP_NICKTEE_RBITCOIN_NETWORK="mainnet"
		# electrs and the apps built around it call mainnet "bitcoin"
		export APP_NICKTEE_RBITCOIN_NETWORK_ELECTRS="bitcoin";;
	*)
		export APP_NICKTEE_RBITCOIN_NETWORK="regtest"
		export APP_NICKTEE_RBITCOIN_NETWORK_ELECTRS="regtest";;
esac

# Each network keeps its own data directory
export APP_NICKTEE_RBITCOIN_DATA_DIR="${NICKTEE_RBITCOIN_DATA_ROOT}/chains/${APP_NICKTEE_RBITCOIN_NETWORK}"

# RPC credentials are generated on first install and kept for the life of the app
NICKTEE_RBITCOIN_ENV_FILE="${EXPORTS_APP_DIR}/.env"
if [[ ! -f "${NICKTEE_RBITCOIN_ENV_FILE}" ]]; then
	NICKTEE_RBITCOIN_RPC_PASS="$(openssl rand -hex 32)"
	echo "export APP_NICKTEE_RBITCOIN_RPC_USER='umbrel'" >> "${NICKTEE_RBITCOIN_ENV_FILE}"
	echo "export APP_NICKTEE_RBITCOIN_RPC_PASS='${NICKTEE_RBITCOIN_RPC_PASS}'" >> "${NICKTEE_RBITCOIN_ENV_FILE}"
fi
. "${NICKTEE_RBITCOIN_ENV_FILE}"

# There is no Tor hidden service for this app. Dependents that print one get
# the same placeholder the Bitcoin Node app exports before Tor is ready.
export APP_NICKTEE_RBITCOIN_RPC_HIDDEN_SERVICE="notyetset.onion"
export APP_NICKTEE_RBITCOIN_P2P_HIDDEN_SERVICE="notyetset.onion"
export APP_NICKTEE_RBITCOIN_P2P_WHITEBIND_PORT="${APP_NICKTEE_RBITCOIN_P2P_PORT}"
export APP_NICKTEE_RBITCOIN_IPC_ENABLED="false"

# Apps that depend on the Bitcoin Node app read APP_BITCOIN_* and apps that
# depend on Electrs read APP_ELECTRS_*. When this app is chosen in their place
# only this file is sourced, so provide both sets. Values already set are left
# alone (`:=`), as the other alternative apps do.
#
# rbitcoin has no ZMQ publisher, so APP_BITCOIN_ZMQ_* is deliberately not set.
# Apps that can poll RPC instead (Lightning Node) use their absence to do so.
for var in \
	NODE_IP \
	DATA_DIR \
	RPC_PORT \
	P2P_PORT \
	P2P_WHITEBIND_PORT \
	NETWORK \
	NETWORK_ELECTRS \
	RPC_USER \
	RPC_PASS \
	RPC_HIDDEN_SERVICE \
	P2P_HIDDEN_SERVICE \
	IPC_ENABLED
do
	bitcoin_var="APP_BITCOIN_${var}"
	rbitcoin_var="APP_NICKTEE_RBITCOIN_${var}"
	export "${bitcoin_var}"="${!bitcoin_var:=${!rbitcoin_var}}"
done

export APP_ELECTRS_IP="${APP_ELECTRS_IP:=${APP_NICKTEE_RBITCOIN_UI_IP}}"
export APP_ELECTRS_NODE_IP="${APP_ELECTRS_NODE_IP:=${APP_NICKTEE_RBITCOIN_NODE_IP}}"
export APP_ELECTRS_NODE_PORT="${APP_ELECTRS_NODE_PORT:=${APP_NICKTEE_RBITCOIN_ELECTRUM_PORT}}"
export APP_ELECTRS_RPC_HIDDEN_SERVICE="${APP_ELECTRS_RPC_HIDDEN_SERVICE:=${APP_NICKTEE_RBITCOIN_RPC_HIDDEN_SERVICE}}"
