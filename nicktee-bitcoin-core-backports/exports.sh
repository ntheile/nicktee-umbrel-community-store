export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_NODE_IP="10.21.24.20"
export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_UI_IP="10.21.24.21"

# The same ports on every network, like the Bitcoin Node app, so apps that
# depend on this one need nothing but a restart after a network switch. Nothing
# is published on the device, so they cannot clash with Bitcoin Node's.
export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_RPC_PORT="8332"
export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_P2P_PORT="8333"
# A second P2P listener that never bans or rate limits, for trusted apps on
# this Umbrel only
export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_P2P_WHITEBIND_PORT="8335"
export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_ZMQ_RAWBLOCK_PORT="28332"
export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_ZMQ_RAWTX_PORT="28333"
export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_ZMQ_HASHBLOCK_PORT="28334"
export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_ZMQ_SEQUENCE_PORT="28335"
export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_ZMQ_HASHTX_PORT="28336"

# bitcoind's data directory, laid out like the Bitcoin Node app's: apps that
# read the RPC cookie mount it read-only and find it at .cookie on mainnet and
# regtest/.cookie on regtest.
NICKTEE_BITCOIN_CORE_BACKPORTS_DATA_ROOT="${EXPORTS_APP_DATA_DIR:-${EXPORTS_APP_DIR}/data}"
export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_DATA_DIR="${NICKTEE_BITCOIN_CORE_BACKPORTS_DATA_ROOT}/bitcoin"

# The network is chosen on the app's page and saved in data/app/settings.json
# with Bitcoin Core's name for it, as the Bitcoin Node app does. The node
# starts on regtest when nothing (or anything unexpected) is saved.
NICKTEE_BITCOIN_CORE_BACKPORTS_CHAIN="$(jq -r '.chain // empty' "${NICKTEE_BITCOIN_CORE_BACKPORTS_DATA_ROOT}/app/settings.json" 2> /dev/null || true)"
case "${NICKTEE_BITCOIN_CORE_BACKPORTS_CHAIN}" in
	main)
		export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_NETWORK="mainnet"
		# electrs and the apps built around it call mainnet "bitcoin"
		export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_NETWORK_ELECTRS="bitcoin";;
	*)
		export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_NETWORK="regtest"
		export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_NETWORK_ELECTRS="regtest";;
esac

# RPC credentials are generated on first install and kept for the life of the app
NICKTEE_BITCOIN_CORE_BACKPORTS_ENV_FILE="${EXPORTS_APP_DIR}/.env"
if [[ ! -f "${NICKTEE_BITCOIN_CORE_BACKPORTS_ENV_FILE}" ]]; then
	NICKTEE_BITCOIN_CORE_BACKPORTS_RPC_PASS="$(openssl rand -hex 32)"
	echo "export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_RPC_USER='umbrel'" >> "${NICKTEE_BITCOIN_CORE_BACKPORTS_ENV_FILE}"
	echo "export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_RPC_PASS='${NICKTEE_BITCOIN_CORE_BACKPORTS_RPC_PASS}'" >> "${NICKTEE_BITCOIN_CORE_BACKPORTS_ENV_FILE}"
fi
. "${NICKTEE_BITCOIN_CORE_BACKPORTS_ENV_FILE}"

# There is no Tor hidden service for this app. Dependents that print one get
# the same placeholder the Bitcoin Node app exports before Tor is ready.
export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_RPC_HIDDEN_SERVICE="notyetset.onion"
export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_P2P_HIDDEN_SERVICE="notyetset.onion"
# Bitcoin Core 29 has no IPC interface. The socket path is where the Bitcoin
# Node app would put it.
export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_IPC_ENABLED="false"
if [[ "${APP_NICKTEE_BITCOIN_CORE_BACKPORTS_NETWORK}" == "regtest" ]]; then
	export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_IPC_SOCKET_RELATIVE_PATH="regtest/node.sock"
else
	export APP_NICKTEE_BITCOIN_CORE_BACKPORTS_IPC_SOCKET_RELATIVE_PATH="node.sock"
fi

# Apps that depend on the Bitcoin Node app read APP_BITCOIN_*. When this app is
# chosen in its place only this file is sourced, so provide the same set.
# Values already set are left alone (`:=`), as the other alternative apps do.
for var in \
	NODE_IP \
	DATA_DIR \
	RPC_PORT \
	P2P_PORT \
	P2P_WHITEBIND_PORT \
	ZMQ_RAWBLOCK_PORT \
	ZMQ_RAWTX_PORT \
	ZMQ_HASHBLOCK_PORT \
	ZMQ_SEQUENCE_PORT \
	ZMQ_HASHTX_PORT \
	NETWORK \
	NETWORK_ELECTRS \
	RPC_USER \
	RPC_PASS \
	RPC_HIDDEN_SERVICE \
	P2P_HIDDEN_SERVICE \
	IPC_ENABLED \
	IPC_SOCKET_RELATIVE_PATH
do
	bitcoin_var="APP_BITCOIN_${var}"
	backports_var="APP_NICKTEE_BITCOIN_CORE_BACKPORTS_${var}"
	export "${bitcoin_var}"="${!bitcoin_var:=${!backports_var}}"
done
