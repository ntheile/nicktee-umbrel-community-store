#!/bin/sh
#
# Runs rbitcoin-node for the Umbrel app on the network saved in
# /data/network (regtest or mainnet; regtest when the file is missing or holds
# anything else). The app's page writes that file. This script watches it and
# restarts the node on the new network when it changes, so switching needs no
# access to Docker.
#
# Each network has its own data directory under /data/chains. The listening
# ports stay the same on every network, so apps that depend on this one need
# no other settings after a switch, only a restart.

set -eu

: "${RPC_USER:?RPC_USER must be set}"
: "${RPC_PASS:?RPC_PASS must be set}"

if [ "$#" -gt 0 ]
then
    echo "This image takes no arguments, got: $*" >&2
    exit 1
fi

DATA=/data
NETWORK_FILE="${DATA}/network"
RUNNING_FILE="${DATA}/running-network"
RPC_PORT="${RPC_PORT:-8332}"
P2P_PORT="${P2P_PORT:-8333}"
ELECTRUM_PORT="${ELECTRUM_PORT:-50001}"
ESPLORA_PORT="${ESPLORA_PORT:-3000}"
POLL_SECONDS=2

saved_network() {
    case "$(tr -d '[:space:]' 2> /dev/null < "${NETWORK_FILE}" || true)" in
        mainnet) echo mainnet ;;
        *) echo regtest ;;
    esac
}

# rbitcoin has no rpcuser/rpcpassword. The one HTTP Basic credential it accepts
# is a Core-format cookie file that it reads and never writes: `user:password`
# with no trailing newline, readable by its owner only. Apps that depend on
# Bitcoin Core on Umbrel are handed a username and password, so write those as
# the cookie before every start.
umask 077
printf '%s:%s' "${RPC_USER}" "${RPC_PASS}" > "${DATA}/rpc.cookie"

child=""
stopping=0
on_signal() {
    stopping=1
    if [ -n "${child}" ]
    then
        kill -TERM "${child}" 2> /dev/null || true
    fi
}
trap on_signal TERM INT

# wait_for_child -> the node's exit status, after it has exited. A trapped
# signal interrupts `wait`, so wait again until the node is really gone.
wait_for_child() {
    status=0
    while :
    do
        wait "${child}" && status=0 || status=$?
        if ! kill -0 "${child}" 2> /dev/null
        then
            return 0
        fi
    done
}

while :
do
    network="$(saved_network)"
    datadir="${DATA}/chains/${network}"
    mkdir -p "${datadir}"

    # --sh-index: address history for Electrum and Esplora, which is what an
    #   Electrum server app is depended on for.
    # The listeners bind every interface of the container so other apps on
    # Umbrel's app network can reach them. The compose file publishes none of
    # them on the device. The P2P listener is reachable only from that network
    # too, so on mainnet the node makes outbound connections only.
    set -- \
        --network "${network}" \
        --datadir "${datadir}" \
        --sh-index \
        --listen "0.0.0.0:${P2P_PORT}" \
        --rpc-listen "0.0.0.0:${RPC_PORT}" \
        --rpc-cookie-file "${DATA}/rpc.cookie" \
        --electrum-listen "0.0.0.0:${ELECTRUM_PORT}" \
        --esplora-listen "0.0.0.0:${ESPLORA_PORT}" \
        --log-level info
    if [ "${network}" = "regtest" ]
    then
        # Regtest has no seeds, and a private test chain should not dial out
        set -- "$@" --no-seeds
    fi

    echo "Starting rbitcoin-node on ${network}, data in ${datadir}"
    rbitcoin-node "$@" &
    child=$!
    printf '%s\n' "${network}" > "${RUNNING_FILE}"

    switching=0
    while [ "${stopping}" -eq 0 ] && kill -0 "${child}" 2> /dev/null
    do
        # Sleep in the background so a stop signal is handled at once
        sleep "${POLL_SECONDS}" &
        wait $! 2> /dev/null || true
        if [ "${stopping}" -eq 0 ] && [ "$(saved_network)" != "${network}" ]
        then
            echo "Network changed to $(saved_network), stopping the node to restart it"
            switching=1
            kill -TERM "${child}" 2> /dev/null || true
            break
        fi
    done

    wait_for_child
    child=""
    rm -f "${RUNNING_FILE}"

    if [ "${stopping}" -eq 1 ]
    then
        exit "${status}"
    fi
    if [ "${switching}" -eq 0 ]
    then
        # The node stopped by itself. Exit so Docker's restart policy applies
        echo "rbitcoin-node exited with status ${status}" >&2
        if [ "${status}" -eq 0 ]
        then
            status=1
        fi
        exit "${status}"
    fi
done
