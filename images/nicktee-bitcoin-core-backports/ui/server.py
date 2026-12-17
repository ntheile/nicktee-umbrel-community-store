#!/usr/bin/env python3
"""Status page for the Bitcoin Core 29.6 Umbrel app.

Shows what the node is doing, chooses its network (regtest or mainnet), and on
regtest mines blocks and sends coins from a wallet. It talks to the node over
the same JSON-RPC endpoint other apps use, so a working page also means the
credentials handed to dependent apps work.

The network is saved in /data/app/settings.json. The node's supervisor watches
that file and restarts bitcoind on the new network; this page never needs
access to Docker.
"""

import base64
import json
import os
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

RPC_HOST = os.environ["RPC_HOST"]
RPC_PORT = int(os.environ.get("RPC_PORT", "8332"))
RPC_USER = os.environ["RPC_USER"]
RPC_PASS = os.environ["RPC_PASS"]
P2P_PORT = int(os.environ.get("P2P_PORT", "8333"))
ZMQ_RAWBLOCK_PORT = int(os.environ.get("ZMQ_RAWBLOCK_PORT", "28332"))
ZMQ_RAWTX_PORT = int(os.environ.get("ZMQ_RAWTX_PORT", "28333"))
ZMQ_HASHBLOCK_PORT = int(os.environ.get("ZMQ_HASHBLOCK_PORT", "28334"))
ZMQ_SEQUENCE_PORT = int(os.environ.get("ZMQ_SEQUENCE_PORT", "28335"))
UI_PORT = int(os.environ.get("UI_PORT", "8080"))

SETTINGS = Path("/data/app/settings.json")
# Names shown on the page and exported to other apps, and Bitcoin Core's names
NETWORKS = {"regtest": "regtest", "mainnet": "main"}
CHAIN_NAMES = {chain: network for network, chain in NETWORKS.items()}
DEFAULT_NETWORK = "regtest"

MAX_BLOCKS_PER_REQUEST = 1000
# Regtest block rewards are paid to this wallet so there are coins to send. It
# is created on first use and lives in the regtest data only.
WALLET = "umbrel-regtest"

STATIC = Path(__file__).parent
FILES = {
    "/": ("index.html", "text/html; charset=utf-8"),
    "/index.html": ("index.html", "text/html; charset=utf-8"),
    "/icon.svg": ("icon.svg", "image/svg+xml"),
}


class RpcError(Exception):
    pass


def rpc(method, params=None, wallet=None, timeout=60):
    body = json.dumps({"jsonrpc": "1.0", "id": "ui", "method": method, "params": params or []}).encode()
    credentials = base64.b64encode(f"{RPC_USER}:{RPC_PASS}".encode()).decode()
    path = f"/wallet/{urllib.parse.quote(wallet)}" if wallet else "/"
    request = urllib.request.Request(
        f"http://{RPC_HOST}:{RPC_PORT}{path}",
        data=body,
        headers={"Content-Type": "application/json", "Authorization": f"Basic {credentials}"},
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            payload = json.load(response)
    except urllib.error.HTTPError as error:
        # The node answers RPC-level errors with a non-200 status and a JSON body
        try:
            payload = json.load(error)
        except ValueError:
            raise RpcError(f"{method}: HTTP {error.code}") from error
    except (urllib.error.URLError, OSError) as error:
        raise RpcError("The node isn't reachable yet. It may be starting or switching networks.") from error
    if payload.get("error"):
        raise RpcError(payload["error"].get("message", str(payload["error"])))
    return payload["result"]


def saved_network():
    try:
        chain = json.loads(SETTINGS.read_text()).get("chain")
    except (OSError, ValueError, AttributeError):
        return DEFAULT_NETWORK
    return CHAIN_NAMES.get(chain, DEFAULT_NETWORK)


def save_network(network):
    if network not in NETWORKS:
        raise RpcError(f"Choose one of: {', '.join(NETWORKS)}")
    try:
        settings = json.loads(SETTINGS.read_text())
        if not isinstance(settings, dict):
            settings = {}
    except (OSError, ValueError):
        settings = {}
    settings["chain"] = NETWORKS[network]
    temporary = SETTINGS.with_suffix(".json.tmp")
    temporary.write_text(json.dumps(settings, indent=2) + "\n")
    temporary.replace(SETTINGS)
    return {"network": network}


def ensure_wallet():
    if WALLET in rpc("listwallets"):
        return
    try:
        rpc("loadwallet", [WALLET])
    except RpcError:
        # Not on disk yet, this is the first use
        rpc("createwallet", [WALLET])


def require_regtest(action):
    chain = rpc("getblockchaininfo")["chain"]
    if chain != "regtest":
        raise RpcError(f"Refusing to {action}: the node is on {CHAIN_NAMES.get(chain, chain)}, not regtest")


def status():
    network = saved_network()
    result = {
        "network": network,
        "node": None,
        "connect": {
            "host": RPC_HOST,
            "rpcPort": RPC_PORT,
            "rpcUser": RPC_USER,
            "rpcPass": RPC_PASS,
            "p2pPort": P2P_PORT,
            "zmqRawBlockPort": ZMQ_RAWBLOCK_PORT,
            "zmqRawTxPort": ZMQ_RAWTX_PORT,
            "zmqHashBlockPort": ZMQ_HASHBLOCK_PORT,
            "zmqSequencePort": ZMQ_SEQUENCE_PORT,
        },
    }
    try:
        chain = rpc("getblockchaininfo")
        info = rpc("getnetworkinfo")
        mempool = rpc("getmempoolinfo")
    except RpcError as error:
        result["error"] = str(error)
        return result
    running = CHAIN_NAMES.get(chain["chain"], chain["chain"])
    node = {
        "network": running,
        "blocks": chain["blocks"],
        "headers": chain["headers"],
        "progress": chain.get("verificationprogress", 0),
        "initialBlockDownload": chain.get("initialblockdownload", False),
        "bestBlockHash": chain["bestblockhash"],
        "version": info.get("subversion", ""),
        "connections": info.get("connections", 0),
        "mempoolTransactions": mempool.get("size", 0),
        "wallet": None,
    }
    if running == "regtest":
        ensure_wallet()
        balances = rpc("getbalances", wallet=WALLET)["mine"]
        node["wallet"] = {"spendable": balances["trusted"], "immature": balances["immature"]}
    result["node"] = node
    return result


def mine(blocks, address):
    if not isinstance(blocks, int) or isinstance(blocks, bool) or not 1 <= blocks <= MAX_BLOCKS_PER_REQUEST:
        raise RpcError(f"Blocks must be a whole number from 1 to {MAX_BLOCKS_PER_REQUEST}")
    require_regtest("mine")
    if not address:
        ensure_wallet()
        address = rpc("getnewaddress", wallet=WALLET)
    hashes = rpc("generatetoaddress", [blocks, address], timeout=600)
    return {"mined": len(hashes), "tip": hashes[-1] if hashes else None}


def send(address, amount):
    if not address:
        raise RpcError("Enter an address to send to")
    if isinstance(amount, bool) or not isinstance(amount, (int, float)) or amount <= 0:
        raise RpcError("The amount must be a number above zero")
    require_regtest("send")
    ensure_wallet()
    return {"txid": rpc("sendtoaddress", [address, amount], wallet=WALLET)}


class Handler(BaseHTTPRequestHandler):
    def send_json(self, code, payload):
        body = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path in FILES:
            name, content_type = FILES[self.path]
            try:
                body = (STATIC / name).read_bytes()
            except OSError:
                self.send_json(404, {"error": "Not found"})
                return
            self.send_response(200)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        elif self.path == "/api/status":
            try:
                self.send_json(200, status())
            except RpcError as error:
                self.send_json(503, {"error": str(error)})
        else:
            self.send_json(404, {"error": "Not found"})

    def do_POST(self):
        if self.path not in ("/api/mine", "/api/send", "/api/network"):
            self.send_json(404, {"error": "Not found"})
            return
        # A cross-site HTML form can't send JSON, so this keeps other sites
        # from acting through a logged-in browser
        if self.headers.get("Content-Type", "").split(";")[0].strip() != "application/json":
            self.send_json(415, {"error": "Send JSON"})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            request = json.loads(self.rfile.read(length) or b"{}")
            if self.path == "/api/network":
                self.send_json(200, save_network(request.get("network")))
                return
            address = str(request.get("address") or "").strip()
            if self.path == "/api/mine":
                self.send_json(200, mine(request.get("blocks"), address))
            else:
                self.send_json(200, send(address, request.get("amount")))
        except (ValueError, AttributeError):
            self.send_json(400, {"error": "The request body must be a JSON object"})
        except RpcError as error:
            self.send_json(400, {"error": str(error)})

    def log_message(self, format, *args):
        # The page polls status every few seconds, which would bury real output
        pass


if __name__ == "__main__":
    print(f"Bitcoin Core status page on :{UI_PORT}, node at {RPC_HOST}:{RPC_PORT}", flush=True)
    ThreadingHTTPServer(("0.0.0.0", UI_PORT), Handler).serve_forever()
