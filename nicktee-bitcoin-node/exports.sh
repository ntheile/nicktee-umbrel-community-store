# IP ADDRESSES
export APP_NICKTEE_BITCOIN_NODE_NODE_IP="10.21.24.30"
export APP_NICKTEE_BITCOIN_NODE_TOR_PROXY_IP="10.21.24.31"
export APP_NICKTEE_BITCOIN_NODE_I2P_DAEMON_IP="10.21.24.32"

# DATA DIR
NICKTEE_BITCOIN_NODE_DATA_ROOT="${EXPORTS_APP_DATA_DIR:-${EXPORTS_APP_DIR}/data}"
export APP_NICKTEE_BITCOIN_NODE_DATA_DIR="${NICKTEE_BITCOIN_NODE_DATA_ROOT}/bitcoin"

# PORTS
# The Bitcoin Node app's ports, on this app's own IP. Nothing is published on
# the device, so they never clash with the Bitcoin Node app's.
export APP_NICKTEE_BITCOIN_NODE_RPC_PORT="8332"
export APP_NICKTEE_BITCOIN_NODE_P2P_PORT="8333"
# Additional inbound P2P listener granting whitelisted permissions (whitebind) to this port; for trusted internal apps only
export APP_NICKTEE_BITCOIN_NODE_P2P_WHITEBIND_PORT="8335"
# The onion listener, the target of the P2P hidden service
export APP_NICKTEE_BITCOIN_NODE_TOR_PORT="8334"
export APP_NICKTEE_BITCOIN_NODE_ZMQ_RAWBLOCK_PORT="28332"
export APP_NICKTEE_BITCOIN_NODE_ZMQ_RAWTX_PORT="28333"
export APP_NICKTEE_BITCOIN_NODE_ZMQ_HASHBLOCK_PORT="28334"
export APP_NICKTEE_BITCOIN_NODE_ZMQ_SEQUENCE_PORT="28335"
export APP_NICKTEE_BITCOIN_NODE_ZMQ_HASHTX_PORT="28336"

# NETWORK
# The app starts on regtest (DEFAULT_CHAIN in docker-compose.yml) until a
# network is saved in its settings, so regtest is the default here too.
export APP_NICKTEE_BITCOIN_NODE_NETWORK="regtest"

# IPC (Bitcoin Core v30.2 and later)
export APP_NICKTEE_BITCOIN_NODE_IPC_ENABLED="false"
export APP_NICKTEE_BITCOIN_NODE_IPC_SOCKET_RELATIVE_PATH="node.sock"

# The network saved in the app's settings, read the way the Bitcoin Node app reads it
{
	NICKTEE_BITCOIN_NODE_CONFIG_FILE="${NICKTEE_BITCOIN_NODE_DATA_ROOT}/app/settings.json"
	if [[ -f "${NICKTEE_BITCOIN_NODE_CONFIG_FILE}" ]]
	then
		nicktee_bitcoin_node_chain=$(jq -r '.chain' "${NICKTEE_BITCOIN_NODE_CONFIG_FILE}")
		case $nicktee_bitcoin_node_chain in
			"main")
				APP_NICKTEE_BITCOIN_NODE_NETWORK="mainnet";;
			"test")
				APP_NICKTEE_BITCOIN_NODE_NETWORK="testnet";;
			"testnet4")
				APP_NICKTEE_BITCOIN_NODE_NETWORK="testnet4";;
			"signet")
				APP_NICKTEE_BITCOIN_NODE_NETWORK="signet";;
			"regtest")
				APP_NICKTEE_BITCOIN_NODE_NETWORK="regtest";;
			*)
				if [[ -n "$nicktee_bitcoin_node_chain" ]] && [[ "$nicktee_bitcoin_node_chain" != "null" ]]; then
					echo "Warning (${EXPORTS_APP_ID}): Invalid network '${nicktee_bitcoin_node_chain}' in settings.json. Exporting the default 'regtest'."
				fi;;
		esac

		nicktee_bitcoin_node_ipc=$(jq -r '.ipc // false' "${NICKTEE_BITCOIN_NODE_CONFIG_FILE}")
		if [[ "$nicktee_bitcoin_node_ipc" == "true" ]]; then
			APP_NICKTEE_BITCOIN_NODE_IPC_ENABLED="true"
		fi
	fi
} > /dev/null || true

case $APP_NICKTEE_BITCOIN_NODE_NETWORK in
	"testnet")
		APP_NICKTEE_BITCOIN_NODE_IPC_SOCKET_RELATIVE_PATH="testnet3/node.sock";;
	"testnet4")
		APP_NICKTEE_BITCOIN_NODE_IPC_SOCKET_RELATIVE_PATH="testnet4/node.sock";;
	"signet")
		APP_NICKTEE_BITCOIN_NODE_IPC_SOCKET_RELATIVE_PATH="signet/node.sock";;
	"regtest")
		APP_NICKTEE_BITCOIN_NODE_IPC_SOCKET_RELATIVE_PATH="regtest/node.sock";;
esac
export APP_NICKTEE_BITCOIN_NODE_NETWORK
export APP_NICKTEE_BITCOIN_NODE_IPC_ENABLED
export APP_NICKTEE_BITCOIN_NODE_IPC_SOCKET_RELATIVE_PATH

# electrs calls mainnet "bitcoin" and every other network by Bitcoin Core's name
export APP_NICKTEE_BITCOIN_NODE_NETWORK_ELECTRS="${APP_NICKTEE_BITCOIN_NODE_NETWORK}"
if [[ "${APP_NICKTEE_BITCOIN_NODE_NETWORK_ELECTRS}" = "mainnet" ]]; then
	APP_NICKTEE_BITCOIN_NODE_NETWORK_ELECTRS="bitcoin"
fi

# RPC and Tor control credentials are generated on first install and kept for
# the life of the app
NICKTEE_BITCOIN_NODE_ENV_FILE="${EXPORTS_APP_DIR}/.env"
if [[ ! -f "${NICKTEE_BITCOIN_NODE_ENV_FILE}" ]]; then
	NICKTEE_BITCOIN_NODE_RPC_PASS="$(openssl rand -hex 32)"
	echo "export APP_NICKTEE_BITCOIN_NODE_RPC_USER='umbrel'" >> "${NICKTEE_BITCOIN_NODE_ENV_FILE}"
	echo "export APP_NICKTEE_BITCOIN_NODE_RPC_PASS='${NICKTEE_BITCOIN_NODE_RPC_PASS}'" >> "${NICKTEE_BITCOIN_NODE_ENV_FILE}"
fi
if ! grep --quiet "APP_NICKTEE_BITCOIN_NODE_TOR_CONTROL_HASH=" "${NICKTEE_BITCOIN_NODE_ENV_FILE}"; then
	# The Bitcoin Node app uses one fixed Tor control password on every
	# device. This app makes its own, and gives Tor its salted hash.
	NICKTEE_BITCOIN_NODE_TOR_CONTROL_PASS="$(openssl rand -hex 32)"
	NICKTEE_BITCOIN_NODE_TOR_CONTROL_HASH="$(python3 -c '
import hashlib, os, sys
# Tor HashedControlPassword: RFC 2440 iterated and salted S2K, SHA-1, count byte 96
salt, indicator = os.urandom(8), 96
count = (16 + (indicator & 15)) << ((indicator >> 4) + 6)
data = salt + sys.argv[1].encode()
digest = hashlib.sha1()
while count > 0:
    chunk = data[:count]
    digest.update(chunk)
    count -= len(chunk)
print("16:" + (salt + bytes([indicator]) + digest.digest()).hex().upper())
' "${NICKTEE_BITCOIN_NODE_TOR_CONTROL_PASS}")"
	echo "export APP_NICKTEE_BITCOIN_NODE_TOR_CONTROL_PASS='${NICKTEE_BITCOIN_NODE_TOR_CONTROL_PASS}'" >> "${NICKTEE_BITCOIN_NODE_ENV_FILE}"
	echo "export APP_NICKTEE_BITCOIN_NODE_TOR_CONTROL_HASH='${NICKTEE_BITCOIN_NODE_TOR_CONTROL_HASH}'" >> "${NICKTEE_BITCOIN_NODE_ENV_FILE}"
fi
. "${NICKTEE_BITCOIN_NODE_ENV_FILE}"

# HIDDEN SERVICES
nicktee_bitcoin_node_rpc_hidden_service_file="${EXPORTS_TOR_DATA_DIR}/app-${EXPORTS_APP_ID}-rpc/hostname"
nicktee_bitcoin_node_p2p_hidden_service_file="${EXPORTS_TOR_DATA_DIR}/app-${EXPORTS_APP_ID}-p2p/hostname"
export APP_NICKTEE_BITCOIN_NODE_RPC_HIDDEN_SERVICE="$(cat "${nicktee_bitcoin_node_rpc_hidden_service_file}" 2>/dev/null || echo "notyetset.onion")"
export APP_NICKTEE_BITCOIN_NODE_P2P_HIDDEN_SERVICE="$(cat "${nicktee_bitcoin_node_p2p_hidden_service_file}" 2>/dev/null || echo "notyetset.onion")"

# Apps that depend on the Bitcoin Node app read APP_BITCOIN_*. When this app is
# chosen in its place only this file is sourced, so provide the same set.
# Values already set are left alone (`:=`), as the other alternative apps do.
for var in \
	NODE_IP \
	TOR_PROXY_IP \
	I2P_DAEMON_IP \
	DATA_DIR \
	RPC_PORT \
	P2P_PORT \
	P2P_WHITEBIND_PORT \
	TOR_PORT \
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
	node_var="APP_NICKTEE_BITCOIN_NODE_${var}"
	export "${bitcoin_var}"="${!bitcoin_var:=${!node_var}}"
done
