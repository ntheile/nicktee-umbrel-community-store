#!/usr/bin/env python3
"""Starts spaced for the Umbrel app.

spaced runs on the network of the Bitcoin node chosen as this app's Bitcoin
dependency. umbrelOS passes that node's network in as SPACES_NETWORK (the
node's APP_BITCOIN_NETWORK). Regtest and mainnet are supported; on any other
network spaced does not start.

The node itself has the last word: spaced starts only once the node answers,
and on the chain the node reports. If that differs from SPACES_NETWORK (the
node was switched to another network and this app hasn't been restarted since)
the node's chain is used and a note is logged.

Each network and each Bitcoin node gets its own Spaces state, under
/data/<network>/nodes/<node address>/. Every Bitcoin app on Umbrel has its own
fixed address, and every regtest node runs its own private chain, so the spaces,
auctions and wallets on one do not exist on another. Switching the app's Bitcoin
dependency switches to that node's state, and switching back brings the earlier
state back.
"""

import base64
import json
import os
import shutil
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

DATA = Path("/data")
# Bitcoin Core's name for each network (getblockchaininfo's "chain") and the
# name spaced and umbrelOS use for it. Only these are supported.
NETWORKS = {"regtest": "regtest", "main": "mainnet"}
# How long to wait for the Bitcoin node before giving up and letting Docker
# restart this container. The node may still be starting when the device boots.
NODE_WAIT_SECONDS = 600


def env(name):
    value = os.environ.get(name, "")
    if not value:
        sys.exit(f"{name} must be set")
    return value


BITCOIN_HOST = env("BITCOIN_RPC_HOST")
BITCOIN_PORT = env("BITCOIN_RPC_PORT")
BITCOIN_USER = env("BITCOIN_RPC_USER")
BITCOIN_PASS = env("BITCOIN_RPC_PASS")
SPACED_RPC_USER = env("SPACED_RPC_USER")
SPACED_RPC_PASS = env("SPACED_RPC_PASS")
SPACED_RPC_PORT = env("SPACED_RPC_PORT")
EXPECTED_NETWORK = os.environ.get("SPACES_NETWORK", "")
BITCOIN_URL = f"http://{BITCOIN_HOST}:{BITCOIN_PORT}"


def log(message):
    print(f"start-spaced: {message}", flush=True)


def refuse(message):
    log(message)
    # Docker restarts the container on failure. Wait first so the message
    # isn't repeated several times a second.
    time.sleep(60)
    sys.exit(1)


def bitcoin_rpc(method, params=None):
    body = json.dumps({"jsonrpc": "1.0", "id": "start-spaced", "method": method, "params": params or []}).encode()
    credentials = base64.b64encode(f"{BITCOIN_USER}:{BITCOIN_PASS}".encode()).decode()
    request = urllib.request.Request(
        f"{BITCOIN_URL}/",
        data=body,
        headers={"Content-Type": "application/json", "Authorization": f"Basic {credentials}"},
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            payload = json.load(response)
    except urllib.error.HTTPError as error:
        payload = json.load(error)
    if payload.get("error"):
        raise RuntimeError(payload["error"].get("message", str(payload["error"])))
    return payload["result"]


def wait_for_node():
    deadline = time.monotonic() + NODE_WAIT_SECONDS
    announced = False
    while True:
        try:
            return bitcoin_rpc("getblockchaininfo")
        except (OSError, ValueError, RuntimeError) as error:
            if time.monotonic() > deadline:
                sys.exit(f"The Bitcoin node at {BITCOIN_URL} did not answer within {NODE_WAIT_SECONDS}s: {error}")
            if not announced:
                log(f"waiting for the Bitcoin node at {BITCOIN_URL} ({error})")
                announced = True
            time.sleep(3)


def first_block_hash(chain_info):
    """The hash of block 1, which tells one regtest chain from another.

    Every regtest chain shares the same genesis block, so block 1 is the
    earliest block that differs. None while the chain is still empty.
    """
    if chain_info["blocks"] < 1:
        return None
    return bitcoin_rpc("getblockhash", [1])


def state_directory(network, chain_info):
    directory = DATA / network / "nodes" / BITCOIN_HOST
    marker = directory / "chain-marker"
    current = first_block_hash(chain_info)

    if marker.exists():
        recorded = marker.read_text().strip()
        if recorded != (current or ""):
            # Same node, different chain: it was reinstalled or reset. The old
            # Spaces state describes blocks that no longer exist, so set it
            # aside instead of letting spaced try to reconcile the two.
            archived = directory.with_name(f"{directory.name}.replaced-{time.strftime('%Y%m%d-%H%M%S')}")
            log(f"the chain on {BITCOIN_HOST} was replaced, moving the old Spaces state to {archived}")
            shutil.move(str(directory), str(archived))

    directory.mkdir(parents=True, exist_ok=True)
    if current:
        marker.write_text(current + "\n")
    return directory


def main():
    if len(sys.argv) > 1:
        sys.exit(f"start-spaced takes no arguments, got: {' '.join(sys.argv[1:])}")

    chain_info = wait_for_node()
    network = NETWORKS.get(chain_info["chain"])
    if network is None:
        refuse(
            f"the Bitcoin node at {BITCOIN_URL} is on '{chain_info['chain']}'. This app supports regtest and mainnet "
            f"only. Switch the node to one of them, or choose another Bitcoin app as this app's Bitcoin dependency."
        )
    if EXPECTED_NETWORK and EXPECTED_NETWORK != network:
        log(
            f"umbrelOS says the Bitcoin node is on {EXPECTED_NETWORK}, but it reports {network}. Using {network}. "
            f"Restart this app after switching the node's network."
        )

    directory = state_directory(network, chain_info)
    log(f"Bitcoin node {BITCOIN_URL} is on {network} at height {chain_info['blocks']}, state in {directory}")

    # Secrets go to spaced through its environment variables rather than its
    # command line, where any process in the container could read them.
    for name, value in (
        ("SPACED_CHAIN", network),
        ("SPACED_DATA_DIR", str(directory)),
        ("SPACED_BITCOIN_RPC_URL", BITCOIN_URL),
        ("SPACED_BITCOIN_RPC_USER", BITCOIN_USER),
        ("SPACED_BITCOIN_RPC_PASSWORD", BITCOIN_PASS),
        ("SPACED_RPC_USER", SPACED_RPC_USER),
        ("SPACED_RPC_PASSWORD", SPACED_RPC_PASS),
        ("SPACED_RPC_PORT", SPACED_RPC_PORT),
    ):
        os.environ[name] = value
    # Listens on every interface of the container so the dashboard and other
    # apps on Umbrel's app network can reach it. The app publishes no ports.
    os.execvp("spaced", ["spaced", "--chain", network, "--rpc-bind", "0.0.0.0"])


if __name__ == "__main__":
    main()
