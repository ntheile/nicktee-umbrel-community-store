export APP_NICKTEE_SPACES_NODE_IP="10.21.24.50"
export APP_NICKTEE_SPACES_DASHBOARD_IP="10.21.24.51"

# spaced's JSON-RPC, on the same port whichever network the app is on
export APP_NICKTEE_SPACES_RPC_PORT="7225"

# RPC credentials for spaced are generated on first install and kept for the
# life of the app
NICKTEE_SPACES_ENV_FILE="${EXPORTS_APP_DIR}/.env"
if [[ ! -f "${NICKTEE_SPACES_ENV_FILE}" ]]; then
	NICKTEE_SPACES_RPC_PASS="$(openssl rand -hex 32)"
	echo "export APP_NICKTEE_SPACES_RPC_USER='umbrel'" >> "${NICKTEE_SPACES_ENV_FILE}"
	echo "export APP_NICKTEE_SPACES_RPC_PASS='${NICKTEE_SPACES_RPC_PASS}'" >> "${NICKTEE_SPACES_ENV_FILE}"
fi
. "${NICKTEE_SPACES_ENV_FILE}"
