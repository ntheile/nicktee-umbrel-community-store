#!/usr/bin/env python3
"""Status page for the nicktee-rbitcoin Umbrel app.

Shows what the node is doing and how far it has synced, switches it between
regtest and mainnet, mines regtest blocks on request and lists the connection
details other apps and tools need. It talks to the node over the same JSON-RPC
endpoint other apps use, so a working page also means the credentials handed
to dependent apps work.

The network is saved in /data/network, which the node container watches: it
restarts the node on the new network within a few seconds of a change.
"""

import base64
import json
import os
import socket
import threading
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

RPC_HOST = os.environ["RPC_HOST"]
RPC_PORT = int(os.environ.get("RPC_PORT", "8332"))
RPC_USER = os.environ["RPC_USER"]
RPC_PASS = os.environ["RPC_PASS"]
P2P_PORT = int(os.environ.get("P2P_PORT", "8333"))
ELECTRUM_PORT = int(os.environ.get("ELECTRUM_PORT", "50001"))
ESPLORA_PORT = int(os.environ.get("ESPLORA_PORT", "3000"))
UI_PORT = int(os.environ.get("UI_PORT", "8080"))

DATA = Path(os.environ.get("DATA_DIR", "/data"))
NETWORK_FILE = DATA / "network"
RUNNING_FILE = DATA / "running-network"
NETWORKS = ("regtest", "mainnet")
DEFAULT_NETWORK = "regtest"
# What getblockchaininfo reports as `chain` on each network
CHAIN_NAMES = {"regtest": "regtest", "mainnet": "main"}

# Mining is refused unless the node itself reports regtest, rather than
# trusting the saved setting
REGTEST_CHAIN = "regtest"
MAX_BLOCKS_PER_REQUEST = 1000
# Pays the block reward to an output anyone can spend (OP_TRUE), so mining
# needs no wallet. rbitcoin has none.
ANYONE_CAN_SPEND = "raw(51)"

RECENT_BLOCKS = 10

INDEX_HTML = (Path(__file__).parent / "index.html").read_bytes()
ICON_SVG = (Path(__file__).parent / "icon.svg").read_bytes()

network_lock = threading.Lock()
block_cache = {}


class RpcError(Exception):
    pass


def saved_network():
    try:
        value = NETWORK_FILE.read_text().strip()
    except OSError:
        return DEFAULT_NETWORK
    return value if value in NETWORKS else DEFAULT_NETWORK


def running_network():
    try:
        value = RUNNING_FILE.read_text().strip()
    except OSError:
        return None
    return value if value in NETWORKS else None


def save_network(network):
    if network not in NETWORKS:
        raise ValueError(f"The network must be one of: {', '.join(NETWORKS)}")
    with network_lock:
        # Write then rename, so the node container never reads half a file
        temporary = NETWORK_FILE.with_suffix(".tmp")
        temporary.write_text(f"{network}\n")
        os.replace(temporary, NETWORK_FILE)


def rpc(method, params=None, timeout=60):
    body = json.dumps({"jsonrpc": "1.0", "id": "ui", "method": method, "params": params or []}).encode()
    credentials = base64.b64encode(f"{RPC_USER}:{RPC_PASS}".encode()).decode()
    request = urllib.request.Request(
        f"http://{RPC_HOST}:{RPC_PORT}/",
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
        raise RpcError(f"The node isn't answering yet ({error})") from error
    if payload.get("error"):
        raise RpcError(f"{method}: {payload['error'].get('message', payload['error'])}")
    return payload["result"]


def reachable_tcp(port):
    try:
        socket.create_connection((RPC_HOST, port), timeout=2).close()
        return True
    except OSError:
        return False


def reachable_esplora():
    try:
        with urllib.request.urlopen(f"http://{RPC_HOST}:{ESPLORA_PORT}/blocks/tip/height", timeout=2) as response:
            return response.status == 200
    except (urllib.error.URLError, OSError):
        return False


def services(rpc_up):
    """Whether each interface other apps use is answering."""
    with ThreadPoolExecutor(max_workers=3) as pool:
        electrum = pool.submit(reachable_tcp, ELECTRUM_PORT)
        esplora = pool.submit(reachable_esplora)
        p2p = pool.submit(reachable_tcp, P2P_PORT)
        return {"rpc": rpc_up, "electrum": electrum.result(), "esplora": esplora.result(), "p2p": p2p.result()}


def block_summary(height):
    block_hash = rpc("getblockhash", [height])
    if block_hash not in block_cache:
        block = rpc("getblock", [block_hash, 1])
        if len(block_cache) > 200:
            block_cache.clear()
        block_cache[block_hash] = {
            "height": block["height"],
            "hash": block["hash"],
            "time": block["time"],
            "transactions": block.get("nTx", len(block.get("tx", []))),
            "size": block.get("size", 0),
        }
    return block_cache[block_hash]


def recent_blocks(tip):
    return [block_summary(height) for height in range(tip, max(tip - RECENT_BLOCKS, -1), -1)]


def node_status():
    chain = rpc("getblockchaininfo")
    network = rpc("getnetworkinfo")
    mempool = rpc("getmempoolinfo")
    headers = max(chain.get("headers", chain["blocks"]), chain["blocks"])
    return {
        "chain": chain["chain"],
        "regtest": chain["chain"] == REGTEST_CHAIN,
        "blocks": chain["blocks"],
        "headers": headers,
        "progress": chain.get("verificationprogress", 1.0 if headers == chain["blocks"] else 0.0),
        "initialBlockDownload": bool(chain.get("initialblockdownload", False)),
        "sizeOnDisk": chain.get("size_on_disk", 0),
        "bestBlockHash": chain["bestblockhash"],
        "version": network.get("subversion", ""),
        "connections": network.get("connections", 0),
        "uptime": rpc("uptime"),
        "mempoolTransactions": mempool.get("size", 0),
        "mempoolBytes": mempool.get("bytes", 0),
        "recentBlocks": recent_blocks(chain["blocks"]),
    }


def status():
    network = saved_network()
    result = {
        "network": network,
        "runningNetwork": running_network(),
        "node": None,
        "error": None,
        "connect": {
            "host": RPC_HOST,
            "rpcPort": RPC_PORT,
            "rpcUser": RPC_USER,
            "rpcPass": RPC_PASS,
            "p2pPort": P2P_PORT,
            "electrumPort": ELECTRUM_PORT,
            "esploraPort": ESPLORA_PORT,
        },
    }
    try:
        result["node"] = node_status()
    except RpcError as error:
        result["error"] = str(error)
    # The node is still on the old network until it has restarted
    result["switching"] = result["node"] is not None and result["node"]["chain"] != CHAIN_NAMES[network]
    result["services"] = services(result["node"] is not None)
    return result


def mine(blocks, address):
    if not isinstance(blocks, int) or isinstance(blocks, bool) or not 1 <= blocks <= MAX_BLOCKS_PER_REQUEST:
        raise RpcError(f"Blocks must be a whole number from 1 to {MAX_BLOCKS_PER_REQUEST}")
    if saved_network() != "regtest":
        raise RpcError("Mining is only available on regtest")
    chain = rpc("getblockchaininfo")["chain"]
    if chain != REGTEST_CHAIN:
        raise RpcError(f"Refusing to mine: the node is on '{chain}', not regtest")
    if address:
        hashes = rpc("generatetoaddress", [blocks, address], timeout=600)
    else:
        hashes = rpc("generatetodescriptor", [blocks, ANYONE_CAN_SPEND], timeout=600)
    return {"mined": len(hashes), "tip": hashes[-1] if hashes else None}


class Handler(BaseHTTPRequestHandler):
    def send_json(self, code, payload):
        body = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def read_json(self):
        try:
            length = int(self.headers.get("Content-Length", "0"))
            request = json.loads(self.rfile.read(length) or b"{}")
        except ValueError:
            request = None
        if not isinstance(request, dict):
            raise ValueError("The request body must be a JSON object")
        return request

    def do_GET(self):
        if self.path in ("/", "/index.html"):
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(INDEX_HTML)))
            self.end_headers()
            self.wfile.write(INDEX_HTML)
        elif self.path == "/icon.svg":
            self.send_response(200)
            self.send_header("Content-Type", "image/svg+xml")
            self.send_header("Content-Length", str(len(ICON_SVG)))
            self.send_header("Cache-Control", "max-age=86400")
            self.end_headers()
            self.wfile.write(ICON_SVG)
        elif self.path == "/api/status":
            self.send_json(200, status())
        else:
            self.send_json(404, {"error": "Not found"})

    def do_POST(self):
        if self.path == "/api/mine":
            try:
                request = self.read_json()
                address = str(request.get("address") or "").strip()
                self.send_json(200, mine(request.get("blocks"), address))
            except ValueError as error:
                self.send_json(400, {"error": str(error)})
            except RpcError as error:
                self.send_json(400, {"error": str(error)})
        elif self.path == "/api/network":
            try:
                request = self.read_json()
                save_network(request.get("network"))
                self.send_json(200, {"network": saved_network()})
            except ValueError as error:
                self.send_json(400, {"error": str(error)})
            except OSError as error:
                self.send_json(500, {"error": f"Couldn't save the network ({error})"})
        else:
            self.send_json(404, {"error": "Not found"})

    def log_message(self, format, *args):
        # The page polls status every few seconds, which would bury real output
        pass


if __name__ == "__main__":
    print(f"rbitcoin status page on :{UI_PORT}, node at {RPC_HOST}:{RPC_PORT}", flush=True)
    ThreadingHTTPServer(("0.0.0.0", UI_PORT), Handler).serve_forever()
