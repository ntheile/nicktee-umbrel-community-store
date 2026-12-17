#!/usr/bin/env python3
"""Runs bitcoind for the Umbrel app on the network chosen on the status page.

The network is saved by the status page in /data/app/settings.json ("chain":
"regtest" or "main") and defaults to regtest. bitcoin.conf is written from it
on every start, so edits to that file are not kept. While the node runs, this
supervisor checks the saved network every few seconds. When it changes,
bitcoind is stopped cleanly and started again on the new network. Every network
keeps its own data, the way Bitcoin Core lays it out: mainnet in
/data/bitcoin, regtest in /data/bitcoin/regtest.

SIGTERM and SIGINT are passed on to bitcoind, which then flushes its databases
and exits; the container exits with it.
"""

import hmac
import json
import os
import secrets
import signal
import subprocess
import sys
import time
from pathlib import Path

SETTINGS = Path("/data/app/settings.json")
DATADIR = Path("/data/bitcoin")
# Added to the user agent other nodes see, /Satoshi:29.6.0(nicktee)/, so a
# peer can tell this community build from an official Bitcoin Core release.
# Bitcoin Core never released a 29.6.
UACOMMENT = "nicktee"

# Values Bitcoin Core accepts for -chain, and its section names in bitcoin.conf
CHAINS = ("regtest", "main")
DEFAULT_CHAIN = "regtest"
POLL_SECONDS = 3


def env(name, default=None):
    value = os.environ.get(name, default)
    if value is None or value == "":
        sys.exit(f"{name} must be set")
    return value


RPC_USER = env("RPC_USER")
RPC_PASS = env("RPC_PASS")
APPS_SUBNET = env("APPS_SUBNET")
RPC_PORT = env("RPC_PORT", "8332")
P2P_PORT = env("P2P_PORT", "8333")
P2P_WHITEBIND_PORT = env("P2P_WHITEBIND_PORT", "8335")
ZMQ = {
    "zmqpubrawblock": env("ZMQ_RAWBLOCK_PORT", "28332"),
    "zmqpubrawtx": env("ZMQ_RAWTX_PORT", "28333"),
    "zmqpubhashblock": env("ZMQ_HASHBLOCK_PORT", "28334"),
    "zmqpubsequence": env("ZMQ_SEQUENCE_PORT", "28335"),
    "zmqpubhashtx": env("ZMQ_HASHTX_PORT", "28336"),
}


def log(message):
    print(f"[bitcoind-umbrel] {message}", flush=True)


def saved_chain():
    try:
        chain = json.loads(SETTINGS.read_text()).get("chain")
    except (OSError, ValueError, AttributeError):
        return DEFAULT_CHAIN
    return chain if chain in CHAINS else DEFAULT_CHAIN


def rpcauth():
    # The salted hash Bitcoin Core's rpcauth.py produces, so the password
    # itself is not written to the data directory or the command line
    salt = secrets.token_hex(16)
    digest = hmac.new(salt.encode(), RPC_PASS.encode(), "sha256").hexdigest()
    return f"{RPC_USER}:{salt}${digest}"


def write_conf(chain):
    lines = [
        "# Written by the Umbrel app on every start. Changes made here are lost.",
        "# The network is chosen on the app's page.",
        "",
        f"[{chain}]",
        "server=1",
        "txindex=1",
        # Reachable from other apps on Umbrel's app network. The app publishes
        # no ports on the device.
        "rpcbind=0.0.0.0",
        f"rpcallowip={APPS_SUBNET}",
        "rpcallowip=127.0.0.1",
        f"rpcport={RPC_PORT}",
        f"rpcauth={rpcauth()}",
        "listen=1",
        f"bind=0.0.0.0:{P2P_PORT}",
        f"port={P2P_PORT}",
        # A second listener for trusted apps on this Umbrel, such as an
        # Electrum server downloading blocks, that are never banned or rate
        # limited
        f"whitebind=noban,download@0.0.0.0:{P2P_WHITEBIND_PORT}",
        *(f"{option}=tcp://0.0.0.0:{port}" for option, port in ZMQ.items()),
        # Jam (JoinMarket) still creates legacy wallets
        "deprecatedrpc=create_bdb",
        # No Tor or I2P in this app, and no port mapping on the router
        "listenonion=0",
        "natpmp=0",
        "discover=0",
    ]
    if chain == "regtest":
        lines += [
            # A private chain: nothing to look for or announce
            "dnsseed=0",
            "fixedseeds=0",
            # Regtest has no fee market to estimate from
            "fallbackfee=0.0001",
            # A regtest chain is tiny, the default cache is wasted memory
            "dbcache=100",
        ]
    DATADIR.mkdir(parents=True, exist_ok=True)
    conf = DATADIR / "bitcoin.conf"
    temporary = conf.with_suffix(".conf.tmp")
    temporary.write_text("\n".join(lines) + "\n")
    temporary.chmod(0o600)
    temporary.replace(conf)


class Supervisor:
    def __init__(self):
        self.process = None
        self.stopping = False
        signal.signal(signal.SIGTERM, self.stop)
        signal.signal(signal.SIGINT, self.stop)

    def stop(self, signum, _frame):
        self.stopping = True
        if self.process and self.process.poll() is None:
            self.process.send_signal(signum)

    def run(self):
        while not self.stopping:
            chain = saved_chain()
            write_conf(chain)
            log(f"Starting bitcoind on {chain}")
            self.process = subprocess.Popen(
                ["bitcoind", f"-chain={chain}", f"-datadir={DATADIR}", "-printtoconsole", f"-uacomment={UACOMMENT}"]
            )
            switching = False
            while True:
                try:
                    code = self.process.wait(timeout=POLL_SECONDS)
                    break
                except subprocess.TimeoutExpired:
                    pass
                if not self.stopping and not switching and saved_chain() != chain:
                    log(f"The network changed to {saved_chain()}, stopping bitcoind to restart it")
                    switching = True
                    self.process.terminate()
            if self.stopping:
                return 0
            if switching:
                continue
            if code != 0:
                # Docker restarts the container (restart: on-failure)
                log(f"bitcoind exited with status {code}")
                return code if code > 0 else 1
            # Stopped from outside, for example with the stop RPC: start again
            log("bitcoind stopped, starting it again")
            time.sleep(1)
        return 0


if __name__ == "__main__":
    sys.exit(Supervisor().run())
