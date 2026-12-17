#!/usr/bin/env python3
"""Registrar dashboard for the Spaces Umbrel app.

Serves the dashboard page and a small JSON API behind it. The API talks to:

- spaced, for everything about spaces and wallets
- the Bitcoin node spaced is connected to, for its network and, on regtest,
  for mining blocks
- subs, the Spaces operator tool, for subdomains (handles like alice@example).
  This server starts one subs process per wallet when it is first needed, on
  regtest only (see SUBDOMAINS_UNAVAILABLE).
"""

import base64
import json
import os
import re
import signal
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

SPACED_URL = f"http://{os.environ['SPACED_RPC_HOST']}:{os.environ.get('SPACED_RPC_PORT', '7218')}/"
SPACED_AUTH = (os.environ["SPACED_RPC_USER"], os.environ["SPACED_RPC_PASS"])
BITCOIN_HOST = os.environ["BITCOIN_RPC_HOST"]
BITCOIN_URL = f"http://{BITCOIN_HOST}:{os.environ['BITCOIN_RPC_PORT']}/"
BITCOIN_AUTH = (os.environ["BITCOIN_RPC_USER"], os.environ["BITCOIN_RPC_PASS"])
UI_PORT = int(os.environ.get("UI_PORT", "8080"))

# Bitcoin Core's name for each supported network (getblockchaininfo's "chain")
# and the name spaced and umbrelOS use for it
NETWORKS = {"regtest": "regtest", "main": "mainnet"}
# Mining, funding from block rewards and subdomains are regtest only. They are
# refused unless both the Bitcoin node and spaced report regtest, rather than
# trusting how anything was started.
REGTEST = "regtest"
MAX_BLOCKS_PER_REQUEST = 5000
# Plain mining pays the reward to an output anyone can spend (OP_TRUE). It works
# on any node, including ones without a wallet.
ANYONE_CAN_SPEND = "raw(51)"
# A block reward can be spent after this many more blocks
COINBASE_MATURITY = 100
# The protocol moves the highest bids from the queue into auction every
# ROLLOUT_INTERVAL blocks, in the block right after a multiple of it.
ROLLOUT_INTERVAL = 144
# spaced takes fee rates in sat/kwu. People think in sat/vB.
SAT_PER_KWU_PER_SAT_PER_VB = 250
# A regtest node has no fee market to estimate from, and spaced refuses to build
# a transaction there without a rate. On mainnet no rate means spaced estimates
# one from the node.
REGTEST_FEE_RATE_SAT_VB = 2
RECENT_TRANSACTIONS = 15

# Subdomain state lives next to spaced's regtest state for the same Bitcoin
# node (see start-spaced), one directory per wallet. Each regtest node has its
# own chain, so the subdomains committed on one do not exist on the other.
SUBS_STATE = Path("/data") / REGTEST / "nodes" / BITCOIN_HOST / "subs"
# Why there are no subdomains outside regtest. subs needs a zero-knowledge proof
# for every batch of subdomains after a space's first. On regtest the prover
# runs in RISC Zero's dev mode, which returns placeholder proofs at once and
# makes subs accept them. Those must never be used on mainnet. A real proof on
# the CPU took about 4.5 minutes and 9.6 GB of memory on 4 cores for a batch of
# 10 (one 2^20-cycle segment), and later batches need two proofs each: more
# memory than many Umbrels have, beside a Bitcoin node.
SUBDOMAINS_UNAVAILABLE = (
    "Subdomains are available on regtest only. Every batch of subdomains after a space's first needs a "
    "zero-knowledge proof. On regtest the app uses instant placeholder proofs, which are never valid on "
    "mainnet. A real proof needs around 10 GB of memory and several minutes of all CPU cores per batch, more "
    "than an Umbrel can spare beside its Bitcoin node. Registering, managing and transferring spaces works on "
    "mainnet as usual."
)
# subs and its prover listen on this container's loopback only (the image
# builds them that way). subs signs with a wallet and has no authentication of
# its own, so it must not be reachable by other apps.
SUBS_FIRST_PORT = 7800
PROVER_PORT = 7790
PROVER_URL = f"http://127.0.0.1:{PROVER_PORT}"
# How long one publish call keeps waiting on the prover before handing back to
# the page, which calls again
PROVING_WAIT_SECONDS = 45
# A wallet name becomes a directory name and a process argument
WALLET_NAME = re.compile(r"^[A-Za-z0-9_-]{1,40}$")
# A subdomain label, the part before the @
SUBDOMAIN_LABEL = re.compile(r"^[a-z0-9]([a-z0-9-]{0,60}[a-z0-9])?$")

INDEX_HTML = (Path(__file__).parent / "index.html").read_bytes()


class ApiError(Exception):
    pass


def json_rpc(url, auth, method, params, version, timeout):
    body = json.dumps({"jsonrpc": version, "id": "dashboard", "method": method, "params": params}).encode()
    credentials = base64.b64encode(f"{auth[0]}:{auth[1]}".encode()).decode()
    request = urllib.request.Request(
        url, data=body, headers={"Content-Type": "application/json", "Authorization": f"Basic {credentials}"}
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            payload = json.load(response)
    except urllib.error.HTTPError as error:
        # Both servers answer RPC-level errors with a JSON body, sometimes on a non-200 status
        try:
            payload = json.load(error)
        except ValueError:
            raise ApiError(f"{method}: HTTP {error.code}") from error
    except (urllib.error.URLError, OSError) as error:
        raise ApiError(f"not reachable ({getattr(error, 'reason', error)})") from error
    if payload.get("error"):
        error = payload["error"]
        message = error.get("message", str(error)) if isinstance(error, dict) else str(error)
        # spaced puts the useful part of a bad-parameters error in `data`
        if isinstance(error, dict) and error.get("data"):
            message = f"{message}: {error['data']}"
        raise ApiError(message)
    return payload.get("result")


def spaced(method, params=None, timeout=60):
    return json_rpc(SPACED_URL, SPACED_AUTH, method, params or [], "2.0", timeout)


def bitcoin(method, params=None, timeout=60):
    return json_rpc(BITCOIN_URL, BITCOIN_AUTH, method, params or [], "1.0", timeout)


def http_json(url, body=None, method=None, timeout=60):
    """A JSON request to subs, which reports errors as {"error": "..."}."""
    data = None if body is None else json.dumps(body).encode()
    request = urllib.request.Request(
        url, data=data, method=method or ("POST" if data is not None else "GET"), headers={"Content-Type": "application/json"}
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        try:
            message = json.load(error).get("error")
        except ValueError:
            message = None
        raise ApiError(message or f"HTTP {error.code}") from error
    except (urllib.error.URLError, OSError) as error:
        raise ApiError(f"not reachable ({getattr(error, 'reason', error)})") from error


class Children:
    """The subs process for each wallet, and the prover, started when first needed."""

    def __init__(self):
        self.lock = threading.Lock()
        self.subs = {}
        self.prover = None

    @staticmethod
    def wait_until_up(process, url, what):
        for _ in range(60):
            if process.poll() is not None:
                raise ApiError(f"{what} stopped as soon as it started (exit code {process.returncode})")
            try:
                urllib.request.urlopen(url, timeout=2).close()
                return
            except urllib.error.HTTPError:
                return
            except (urllib.error.URLError, OSError):
                time.sleep(0.5)
        raise ApiError(f"{what} did not start in time")

    def stop_all(self):
        with self.lock:
            processes = [process for process, _ in self.subs.values()]
            if self.prover is not None:
                processes.append(self.prover)
            for process in processes:
                if process.poll() is None:
                    process.terminate()
            for process in processes:
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    process.kill()
            self.subs = {}
            self.prover = None

    def subs_url(self, wallet):
        if not WALLET_NAME.match(wallet):
            raise ApiError("Choose a wallet first")
        require_subdomains()
        with self.lock:
            running = self.subs.get(wallet)
            if running and running[0].poll() is None:
                return running[1]
            port = SUBS_FIRST_PORT + len(self.subs) if not running else int(running[1].rsplit(":", 1)[1])
            directory = SUBS_STATE / wallet
            directory.mkdir(parents=True, exist_ok=True)
            spaced = urllib.parse.urlparse(SPACED_URL)
            process = subprocess.Popen(
                [
                    "subs",
                    "--port", str(port),
                    "--data-dir", str(directory),
                    "--wallet", wallet,
                    "--rpc-url", f"http://{spaced.netloc}",
                    "--rpc-user", SPACED_AUTH[0],
                    "--rpc-password", SPACED_AUTH[1],
                ],
                # Accepts the placeholder proofs the dev-mode prover returns.
                # Regtest only: require_subdomains() above.
                env={**os.environ, "RISC0_DEV_MODE": "1"},
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            url = f"http://127.0.0.1:{port}"
            self.subs[wallet] = (process, url)
            self.wait_until_up(process, f"{url}/status", "The subdomain service")
            return url

    def prover_url(self):
        require_subdomains()
        with self.lock:
            if self.prover is None or self.prover.poll() is not None:
                # Dev mode makes the prover return placeholder proofs at once
                # instead of spending minutes of CPU and gigabytes of memory on
                # a real one. That is the right trade on a regtest chain, and
                # it means these proofs are not valid anywhere else. Never
                # reached on another network: require_subdomains() above.
                self.prover = subprocess.Popen(
                    ["subs-prover", "--server", "--server-port", str(PROVER_PORT)],
                    env={**os.environ, "RISC0_DEV_MODE": "1"},
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                )
                self.wait_until_up(self.prover, f"{PROVER_URL}/health", "The prover")
            return PROVER_URL


children = Children()


def network_of(chain):
    return NETWORKS.get(chain, chain)


def require_regtest(action):
    chain = bitcoin("getblockchaininfo")["chain"]
    if chain != REGTEST:
        raise ApiError(f"Can't {action} on {network_of(chain)}: the Bitcoin node isn't on regtest")
    network = spaced("getserverinfo")["network"]
    if network != REGTEST:
        raise ApiError(f"Can't {action} on {network}: spaced isn't on regtest")


def subdomains_available():
    """Whether subdomains can be used: only when the node and spaced are both on regtest.

    subs and the prover run in RISC Zero's dev mode, so this is what keeps
    placeholder proofs off every other network. It is checked on every use
    rather than once, because the Bitcoin node can be switched to another
    network while this server keeps running, and any subs or prover still
    running is stopped as soon as the answer is no.
    """
    available = bitcoin("getblockchaininfo")["chain"] == REGTEST and spaced("getserverinfo")["network"] == REGTEST
    if not available:
        children.stop_all()
    return available


def require_subdomains():
    if not subdomains_available():
        raise ApiError(SUBDOMAINS_UNAVAILABLE)


def subs(wallet, path, body=None, method=None, timeout=120):
    return http_json(children.subs_url(wallet) + path, body, method, timeout)


def wallet_rpc(method, wallet, *params, timeout=60):
    """Calls a spaced wallet method, loading the wallet first if it has to.

    spaced keeps wallets on disk but only works with the ones that are loaded,
    and it starts with none loaded. Without this every wallet would stop working
    in the dashboard whenever spaced restarts.
    """
    try:
        return spaced(method, [wallet, *params], timeout)
    except ApiError as error:
        if "not loaded" not in str(error):
            raise
    spaced("walletload", [wallet])
    return spaced(method, [wallet, *params], timeout)


def next_rollout_height(height):
    """The next block in which the protocol rolls spaces out into auction."""
    return (height // ROLLOUT_INTERVAL + 1) * ROLLOUT_INTERVAL + 1 if height % ROLLOUT_INTERVAL else height + 1


def bitcoin_status():
    try:
        chain = bitcoin("getblockchaininfo")
        network = bitcoin("getnetworkinfo")
    except ApiError as error:
        return {"error": str(error)}
    return {
        "chain": chain["chain"],
        "network": network_of(chain["chain"]),
        "headers": chain["headers"],
        "initialBlockDownload": chain.get("initialblockdownload", False),
        "blocks": chain["blocks"],
        "bestBlockHash": chain["bestblockhash"],
        "version": network.get("subversion", "").strip("/"),
        "host": urllib.parse.urlparse(BITCOIN_URL).netloc,
    }


def spaced_status():
    try:
        info = spaced("getserverinfo")
    except ApiError as error:
        return {"error": str(error)}
    return {
        "network": info["network"],
        "height": info["tip"]["height"],
        "ready": info["ready"],
        "progress": info["progress"],
    }


def wallet_state(name):
    info = wallet_rpc("walletgetinfo", name)
    balance = spaced("walletgetbalance", [name])
    return {
        "name": name,
        "syncedTo": info["tip"],
        "balance": balance["balance"],
        "details": balance["details"],
        "spaces": spaced("walletlistspaces", [name]),
        "transactions": spaced("walletlisttransactions", [name, RECENT_TRANSACTIONS, 0]),
    }


def state(wallet):
    result = {"bitcoin": bitcoin_status(), "spaced": spaced_status(), "wallets": [], "wallet": None, "rollout": []}
    result["connect"] = {
        "spacedUrl": SPACED_URL.rstrip("/"),
        # [user, password]
        "spacedCredentials": list(SPACED_AUTH),
        "bitcoinUrl": BITCOIN_URL.rstrip("/"),
    }
    result["regtest"] = result["bitcoin"].get("chain") == REGTEST and result["spaced"].get("network") == REGTEST
    result["network"] = result["spaced"].get("network") or result["bitcoin"].get("network")
    result["supported"] = result["bitcoin"].get("chain") in NETWORKS if "chain" in result["bitcoin"] else True
    result["subdomains"] = {"available": result["regtest"], "reason": "" if result["regtest"] else SUBDOMAINS_UNAVAILABLE}
    if not result["regtest"] and "error" not in result["bitcoin"] and "error" not in result["spaced"]:
        # Off regtest nothing may keep running in dev mode
        children.stop_all()
    if "blocks" in result["bitcoin"]:
        result["nextRollout"] = next_rollout_height(result["bitcoin"]["blocks"])
    if "error" in result["spaced"]:
        return result

    result["wallets"] = spaced("listwallets")
    result["rollout"] = spaced("getrollout", [0])
    if wallet and wallet in result["wallets"]:
        try:
            result["wallet"] = wallet_state(wallet)
        except ApiError as error:
            # A wallet that is still loading shouldn't blank the whole page
            result["wallet"] = {"name": wallet, "error": str(error)}
    return result


def whole_number(value, name, minimum, maximum):
    if isinstance(value, bool) or not isinstance(value, int) or not minimum <= value <= maximum:
        raise ApiError(f"{name} must be a whole number from {minimum} to {maximum}")
    return value


def mine(body):
    require_regtest("mine")
    height = bitcoin("getblockcount")
    if "toHeight" in body:
        target = whole_number(body["toHeight"], "The target height", height + 1, height + MAX_BLOCKS_PER_REQUEST)
        blocks = target - height
    else:
        blocks = whole_number(body.get("blocks"), "Blocks", 1, MAX_BLOCKS_PER_REQUEST)
    bitcoin("generatetodescriptor", [blocks, ANYONE_CAN_SPEND], timeout=900)
    return {"mined": blocks, "height": height + blocks}


def fund(body):
    """Gives a wallet a spendable block reward.

    Mines one block that pays the wallet, then enough blocks on top for that
    reward to mature. Regtest has no other source of coins.
    """
    require_regtest("fund a wallet")
    wallet = str(body.get("wallet") or "")
    address = wallet_rpc("walletgetnewaddress", wallet, "Coin")
    bitcoin("generatetoaddress", [1, address], timeout=300)
    bitcoin("generatetodescriptor", [COINBASE_MATURITY, ANYONE_CAN_SPEND], timeout=900)
    return {"mined": COINBASE_MATURITY + 1, "address": address}


def create_wallet(body):
    name = str(body.get("name") or "").strip()
    if not WALLET_NAME.match(name):
        raise ApiError("A wallet name can use letters, numbers, hyphens and underscores, up to 40 characters")
    # walletcreate answers with the recovery phrase, the only time spaced shows it
    return {"name": name, "mnemonic": spaced("walletcreate", [name])}


def new_address(body):
    kind = body.get("kind")
    if kind not in ("Coin", "Space"):
        raise ApiError("kind must be 'Coin' or 'Space'")
    return {"address": wallet_rpc("walletgetnewaddress", str(body.get("wallet") or ""), kind)}


def fee_rate_of(body):
    """The fee rate in sat/vB from a request, or None to let spaced estimate it.

    Regtest always gets an explicit rate, since there is nothing to estimate from.
    """
    fee_rate = body.get("feeRate")
    if fee_rate is None:
        chain = bitcoin("getblockchaininfo")["chain"]
        return REGTEST_FEE_RATE_SAT_VB if chain == REGTEST else None
    if isinstance(fee_rate, bool) or not isinstance(fee_rate, (int, float)) or not 1 <= fee_rate <= 1000:
        raise ApiError("The fee rate must be from 1 to 1000 sat/vB")
    return fee_rate


def wallet_request(body):
    """Builds, signs and broadcasts one wallet action: open, bid, register, transfer or send."""
    request = body.get("request")
    if not isinstance(request, dict) or "request" not in request:
        raise ApiError("request must be an object with a 'request' type")
    fee_rate = fee_rate_of(body)
    builder = {
        "requests": [request],
        "fee_rate": None if fee_rate is None else round(fee_rate * SAT_PER_KWU_PER_SAT_PER_VB),
        "dust": None,
        "force": bool(body.get("force", False)),
        "confirmed_only": False,
        "skip_tx_check": False,
    }
    response = wallet_rpc("walletsendrequest", str(body.get("wallet") or ""), builder, timeout=120)
    return {"transactions": response["result"]}


def lookup(query):
    name = space_name((query.get("name") or [""])[0])
    return {"name": name, "space": spaced("getspace", [name])}


def space_name(value):
    name = str(value or "").strip().lower()
    if not name:
        raise ApiError("Enter a space name, for example @example")
    return name if name.startswith("@") else "@" + name


def can_operate(wallet, space):
    """Whether the space has been set up for subdomains and this wallet controls it."""
    try:
        return bool(wallet_rpc("walletcanoperate", wallet, space))
    except ApiError:
        # spaced answers with an error rather than false for a space that has
        # not been set up, or that does not exist
        return False


def next_step(pipeline):
    """The one thing to do next to get subdomains from saved to live on Bitcoin."""
    steps = pipeline.get("steps") or {}
    if pipeline.get("has_pending"):
        if steps.get("proving") == "in_progress" or steps.get("broadcast") == "in_progress":
            return {"action": "publish", "label": "Continue publishing"}
        if steps.get("confirmed") == "in_progress":
            return {"action": "mine", "blocks": 1, "label": "Mine a block to confirm"}
        if steps.get("finalized") == "in_progress":
            # subs reports this step as "<confirmations>/<needed> confirmations"
            progress = re.match(r"(\d+)/(\d+)", pipeline.get("message") or "")
            blocks = int(progress.group(2)) - int(progress.group(1)) if progress else 150
            return {"action": "mine", "blocks": max(blocks, 1), "label": f"Mine {max(blocks, 1)} blocks to finalize"}
    staged = pipeline.get("staged_count") or 0
    if staged and not pipeline.get("has_pending"):
        return {"action": "publish", "label": f"Publish {staged} subdomain{'' if staged == 1 else 's'}"}
    return {"action": "none", "label": ""}


def subdomains(query):
    wallet = (query.get("wallet") or [""])[0]
    space = space_name((query.get("space") or [""])[0])
    if not subdomains_available():
        return {"space": space, "available": False, "reason": SUBDOMAINS_UNAVAILABLE, "enabled": False, "handles": [], "pipeline": None, "next": {"action": "none", "label": ""}}
    if not can_operate(wallet, space):
        return {"space": space, "available": True, "enabled": False, "handles": [], "pipeline": None, "next": {"action": "none", "label": ""}}

    # Listing the handles also makes subs load the space, creating its state the first time
    listing = subs(wallet, f"/spaces/{space}/handles?per_page=500")
    pipeline = subs(wallet, f"/spaces/{space}/pipeline")
    steps = pipeline.get("steps") or {}
    publishing = pipeline.get("has_pending") and steps.get("confirmed") != "complete"
    handles = []
    for handle in listing["handles"]:
        if handle["status"] == "staged":
            status = "draft"
        elif publishing and handle.get("commitment_idx") == pipeline.get("commitment_idx"):
            status = "publishing"
        else:
            status = "live"
        handles.append(
            {
                "label": handle["name"],
                "handle": f"{handle['name']}{space}",
                "status": status,
                "scriptPubkey": handle["script_pubkey"],
                "commitmentRoot": handle.get("commitment_root"),
            }
        )
    handles.sort(key=lambda handle: handle["label"])
    return {
        "space": space,
        "available": True,
        "enabled": True,
        "handles": handles,
        "pipeline": {key: pipeline.get(key) for key in ("steps", "message", "staged_count", "has_pending", "root", "txid")},
        "next": next_step(pipeline),
    }


def enable_subdomains(body):
    """Sets a registered space up to have subdomains. One on-chain transaction.

    Refused off regtest: it would spend money on something this app can't
    then publish.
    """
    require_subdomains()
    space = space_name(body.get("space"))
    return wallet_request({**body, "request": {"request": "operate", "subject": space}})


def add_subdomain(body):
    wallet = str(body.get("wallet") or "")
    space = space_name(body.get("space"))
    label = str(body.get("label") or "").strip().lower()
    if not SUBDOMAIN_LABEL.match(label):
        raise ApiError("A subdomain can use lowercase letters, numbers and hyphens, and can't start or end with a hyphen")
    handle = f"{label}{space}"
    # subs generates a key pair for the subdomain. Whoever holds the private
    # key owns it, so it is handed back to be shown once.
    generated = subs(wallet, "/requests/generate", {"handle": handle})
    added = subs(wallet, "/requests", {"requests": [generated["request"]]})
    if not added.get("total_added"):
        raise ApiError(f"{handle} already exists")
    return {"handle": handle, "privateKey": generated["private_key"], "scriptPubkey": generated["request"]["script_pubkey"]}


def remove_subdomain(body):
    wallet = str(body.get("wallet") or "")
    space = space_name(body.get("space"))
    subs(wallet, f"/spaces/{space}/remove", {"handles": [str(body.get("label") or "")]})
    return {"removed": True}


def publish_subdomains(body):
    """Moves a space's saved subdomains as far towards Bitcoin as it can in one call.

    Saves them into the space's tree, proves the change when the space already
    has a commitment on-chain, then broadcasts the new commitment. Confirming
    and finalizing take blocks, which the page mines separately.
    """
    require_subdomains()
    wallet = str(body.get("wallet") or "")
    space = space_name(body.get("space"))
    pipeline_path = f"/spaces/{space}/pipeline"
    pipeline = subs(wallet, pipeline_path)

    if pipeline.get("staged_count") and not pipeline.get("has_pending"):
        subs(wallet, f"/spaces/{space}/commit", {})
        pipeline = subs(wallet, pipeline_path)

    # A change to a space that already has a commitment on Bitcoin needs a
    # proof, made in two jobs (a step, then a fold). Each job is pushed to the
    # prover and polled until subs has collected its proof.
    deadline = time.monotonic() + PROVING_WAIT_SECONDS
    poll_failures = 0
    while (pipeline.get("steps") or {}).get("proving") == "in_progress":
        subs(wallet, "/config", {"prover_endpoint": children.prover_url()})
        if not pipeline.get("proving_job_active"):
            pushed = subs(wallet, f"/spaces/{space}/proving/push", {})
            if not pushed.get("success"):
                raise ApiError(pushed.get("message") or "The prover did not accept the job")
        try:
            polled = subs(wallet, f"/spaces/{space}/proving/poll", {})
            poll_failures = 0
        except ApiError:
            # A poll can race the one before it and ask for a proof subs has
            # already collected. Look at the pipeline again before giving up.
            poll_failures += 1
            if poll_failures >= 3:
                raise
            polled = {}
        if polled.get("status") == "failed":
            raise ApiError(f"Proving failed: {polled.get('message') or 'no reason given'}")
        pipeline = subs(wallet, pipeline_path)
        if time.monotonic() > deadline:
            return {"state": "proving", "message": pipeline.get("message")}
        time.sleep(1)

    txid = None
    if (pipeline.get("steps") or {}).get("broadcast") == "in_progress":
        txid = subs(wallet, f"/spaces/{space}/broadcast", {"fee_rate": fee_rate_of(body)})["txid"]
    return {"state": "broadcast" if txid else "idle", "txid": txid}


def certificate(query):
    wallet = (query.get("wallet") or [""])[0]
    handle = (query.get("handle") or [""])[0]
    return {"handle": handle, **subs(wallet, f"/certs/{urllib.parse.quote(handle, safe='@')}")}


def console(body):
    """Runs any spaced RPC method. This is the owner's own node, behind umbrelOS sign-in."""
    method = body.get("method")
    params = body.get("params", [])
    if not isinstance(method, str) or not method:
        raise ApiError("method must be a string")
    if not isinstance(params, list):
        raise ApiError("params must be a JSON array")
    return {"result": spaced(method, params, timeout=300)}


POST_ROUTES = {
    "/api/mine": mine,
    "/api/fund": fund,
    "/api/wallets": create_wallet,
    "/api/address": new_address,
    "/api/request": wallet_request,
    "/api/rpc": console,
    "/api/subdomains/enable": enable_subdomains,
    "/api/subdomains/add": add_subdomain,
    "/api/subdomains/remove": remove_subdomain,
    "/api/subdomains/publish": publish_subdomains,
}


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
        url = urllib.parse.urlparse(self.path)
        query = urllib.parse.parse_qs(url.query)
        try:
            if url.path in ("/", "/index.html"):
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(INDEX_HTML)))
                self.end_headers()
                self.wfile.write(INDEX_HTML)
            elif url.path == "/api/state":
                self.send_json(200, state((query.get("wallet") or [""])[0]))
            elif url.path == "/api/space":
                self.send_json(200, lookup(query))
            elif url.path == "/api/subdomains":
                self.send_json(200, subdomains(query))
            elif url.path == "/api/subdomains/certificate":
                self.send_json(200, certificate(query))
            else:
                self.send_json(404, {"error": "Not found"})
        except ApiError as error:
            self.send_json(400, {"error": str(error)})

    def do_POST(self):
        handler = POST_ROUTES.get(urllib.parse.urlparse(self.path).path)
        if not handler:
            self.send_json(404, {"error": "Not found"})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            body = json.loads(self.rfile.read(length) or b"{}")
            if not isinstance(body, dict):
                raise ValueError
            self.send_json(200, handler(body))
        except ValueError:
            self.send_json(400, {"error": "The request body must be a JSON object"})
        except ApiError as error:
            self.send_json(400, {"error": str(error)})

    def log_message(self, format, *args):
        # The page polls every few seconds, which would bury real output
        pass


def stop(signum, frame):
    # Docker stops the container with SIGTERM. As process 1, Python would
    # otherwise ignore it and be killed ten seconds later, leaving subs and the
    # prover to be killed with it.
    children.stop_all()
    sys.exit(0)


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, stop)
    print(f"Spaces dashboard on :{UI_PORT}, spaced at {SPACED_URL}, Bitcoin node at {BITCOIN_URL}", flush=True)
    ThreadingHTTPServer(("0.0.0.0", UI_PORT), Handler).serve_forever()
