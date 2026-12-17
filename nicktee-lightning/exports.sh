export APP_NICKTEE_LIGHTNING_IP="10.21.24.40"
export APP_NICKTEE_LIGHTNING_NODE_IP="10.21.24.41"

# LND listens on the same ports it publishes on the device. They differ from
# the official Lightning Node app (9735, 8080, 10009) so both apps can run on
# one device.
export APP_NICKTEE_LIGHTNING_NODE_PORT="9737"
export APP_NICKTEE_LIGHTNING_NODE_REST_PORT="8280"
export APP_NICKTEE_LIGHTNING_NODE_GRPC_PORT="10019"

# Which Bitcoin node app this app uses: the official Bitcoin Node app or one of
# the alternatives the user picked for the "bitcoin" dependency.
nicktee_lightning_backend=""
if [[ -f "${EXPORTS_APP_DIR}/settings.yml" ]]; then
	if command -v yq > /dev/null 2>&1; then
		nicktee_lightning_backend="$(yq e '.dependencies.bitcoin // ""' "${EXPORTS_APP_DIR}/settings.yml" 2> /dev/null || true)"
	else
		nicktee_lightning_backend="$(awk '/^dependencies:/ { d = 1; next } /^[^ ]/ { d = 0 } d && $1 == "bitcoin:" { print $2; exit }' "${EXPORTS_APP_DIR}/settings.yml" 2> /dev/null || true)"
	fi
fi
if [[ ! "${nicktee_lightning_backend}" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
	nicktee_lightning_backend="bitcoin"
fi
export APP_NICKTEE_LIGHTNING_BITCOIN_BACKEND="${nicktee_lightning_backend}"

# State layout
#
# Mainnet is one chain whichever node app serves it, so it has a single LND
# data directory and the same wallet stays in use when the user switches node
# app. It is at the same place as in the official app: data/lnd and
# data/lightning.
#
# Regtest and the test networks are separate chains for every node app, so
# each network and node app gets its own directory:
# data/<network>/<node app>/lnd and data/<network>/<node app>/lightning.
#
# Nothing is moved or deleted when the network or node app changes; switching
# back finds the earlier wallet where it was.
nicktee_lightning_data_root="${EXPORTS_APP_DATA_DIR:-${EXPORTS_APP_DIR}/data}"
nicktee_lightning_state_dir="${nicktee_lightning_data_root}"
if [[ -n "${APP_BITCOIN_NETWORK:-}" && "${APP_BITCOIN_NETWORK}" != "mainnet" ]]; then
	nicktee_lightning_state_dir="${nicktee_lightning_data_root}/${APP_BITCOIN_NETWORK}/${nicktee_lightning_backend}"
fi
export APP_NICKTEE_LIGHTNING_STATE_DIR="${nicktee_lightning_state_dir}"
export APP_NICKTEE_LIGHTNING_NODE_DATA_DIR="${nicktee_lightning_state_dir}/lnd"
export APP_NICKTEE_LIGHTNING_WEB_DATA_DIR="${nicktee_lightning_state_dir}/lightning"

BIN_ARGS=()
BIN_ARGS+=( "--configfile=/data/.lnd/umbrel-lnd.conf" )
# [Application Options]
BIN_ARGS+=( "--listen=0.0.0.0:${APP_NICKTEE_LIGHTNING_NODE_PORT}" )
BIN_ARGS+=( "--rpclisten=0.0.0.0:${APP_NICKTEE_LIGHTNING_NODE_GRPC_PORT}" )
BIN_ARGS+=( "--restlisten=0.0.0.0:${APP_NICKTEE_LIGHTNING_NODE_REST_PORT}" )

# [Bitcoin]
BIN_ARGS+=( "--bitcoin.active" )
if [[ "${APP_BITCOIN_NETWORK:-}" == "mainnet" ]]; then
	BIN_ARGS+=( "--bitcoin.mainnet" )
elif [[ "${APP_BITCOIN_NETWORK:-}" == "testnet" ]]; then
	BIN_ARGS+=( "--bitcoin.testnet" )
elif [[ "${APP_BITCOIN_NETWORK:-}" == "testnet4" ]]; then
	BIN_ARGS+=( "--bitcoin.testnet4" )
elif [[ "${APP_BITCOIN_NETWORK:-}" == "signet" ]]; then
	BIN_ARGS+=( "--bitcoin.signet" )
elif [[ "${APP_BITCOIN_NETWORK:-}" == "regtest" ]]; then
	BIN_ARGS+=( "--bitcoin.regtest" )
	# A private regtest chain has no channel graph or DNS seeds to find peers in
	BIN_ARGS+=( "--nobootstrap" )
else
	echo "Warning (${EXPORTS_APP_ID}): Bitcoin Network '${APP_BITCOIN_NETWORK:-}' is not supported" >&2
fi
BIN_ARGS+=( "--bitcoin.node=bitcoind" )

# [Bitcoind]
BIN_ARGS+=( "--bitcoind.rpchost=${APP_BITCOIN_NODE_IP:-}:${APP_BITCOIN_RPC_PORT:-}" )
BIN_ARGS+=( "--bitcoind.rpcuser=${APP_BITCOIN_RPC_USER:-}" )
BIN_ARGS+=( "--bitcoind.rpcpass=${APP_BITCOIN_RPC_PASS:-}" )
# Node apps that publish ZMQ (the official Bitcoin Node app and Bitcoin Core
# based alternatives) export both ZMQ ports. Others, such as rbitcoin, have no
# ZMQ publisher; LND then polls the node over RPC.
if [[ -n "${APP_BITCOIN_ZMQ_RAWBLOCK_PORT:-}" && -n "${APP_BITCOIN_ZMQ_RAWTX_PORT:-}" ]]; then
	export APP_NICKTEE_LIGHTNING_BITCOIN_NOTIFICATIONS="zmq"
	BIN_ARGS+=( "--bitcoind.zmqpubrawblock=tcp://${APP_BITCOIN_NODE_IP:-}:${APP_BITCOIN_ZMQ_RAWBLOCK_PORT}" )
	BIN_ARGS+=( "--bitcoind.zmqpubrawtx=tcp://${APP_BITCOIN_NODE_IP:-}:${APP_BITCOIN_ZMQ_RAWTX_PORT}" )
else
	export APP_NICKTEE_LIGHTNING_BITCOIN_NOTIFICATIONS="rpcpolling"
	BIN_ARGS+=( "--bitcoind.rpcpolling" )
	# LND's default of one minute is fine for mainnet's ten-minute blocks, but
	# slow for regtest, where blocks are mined on demand.
	if [[ "${APP_BITCOIN_NETWORK:-}" == "regtest" ]]; then
		BIN_ARGS+=( "--bitcoind.blockpollinginterval=10s" )
		BIN_ARGS+=( "--bitcoind.txpollinginterval=10s" )
	fi
fi

# [tor]
BIN_ARGS+=( "--tor.active" )
BIN_ARGS+=( "--tor.v3" )
BIN_ARGS+=( "--tor.control=${TOR_PROXY_IP:-}:29051" )
BIN_ARGS+=( "--tor.socks=${TOR_PROXY_IP:-}:${TOR_PROXY_PORT:-}" )
BIN_ARGS+=( "--tor.targetipaddress=${APP_NICKTEE_LIGHTNING_NODE_IP}" )
BIN_ARGS+=( "--tor.password=${TOR_PASSWORD:-}" )

export APP_NICKTEE_LIGHTNING_COMMAND=$(IFS=" "; echo "${BIN_ARGS[@]}")
unset BIN_ARGS

rest_hidden_service_file="${EXPORTS_TOR_DATA_DIR}/app-${EXPORTS_APP_ID}-rest/hostname"
grpc_hidden_service_file="${EXPORTS_TOR_DATA_DIR}/app-${EXPORTS_APP_ID}-grpc/hostname"
export APP_NICKTEE_LIGHTNING_REST_HIDDEN_SERVICE="$(cat "${rest_hidden_service_file}" 2>/dev/null || echo "notyetset.onion")"
export APP_NICKTEE_LIGHTNING_GRPC_HIDDEN_SERVICE="$(cat "${grpc_hidden_service_file}" 2>/dev/null || echo "notyetset.onion")"

# Apps that depend on the Lightning Node app read APP_LIGHTNING_*. When this app
# is chosen in its place only this file is sourced, so export the same names.
for var in \
	IP \
	NODE_IP \
	NODE_PORT \
	NODE_REST_PORT \
	NODE_GRPC_PORT \
	NODE_DATA_DIR \
	COMMAND \
	REST_HIDDEN_SERVICE \
	GRPC_HIDDEN_SERVICE
do
	nicktee_lightning_var="APP_NICKTEE_LIGHTNING_${var}"
	export "APP_LIGHTNING_${var}"="${!nicktee_lightning_var}"
done
unset var nicktee_lightning_var nicktee_lightning_backend nicktee_lightning_data_root nicktee_lightning_state_dir
