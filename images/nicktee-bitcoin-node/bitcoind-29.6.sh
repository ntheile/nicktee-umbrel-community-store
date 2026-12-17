#!/bin/sh
# Installed as /opt/bitcoind/v29.6/bitcoind. Starts the real binary with a user
# agent comment, so other nodes see /Satoshi:29.6.0(nicktee)/ and can tell this
# community build from an official Bitcoin Core release. Bitcoin Core never
# released a 29.6. Only this version gets the comment: the official releases in
# the image run as Umbrel ships them.
exec /opt/bitcoind/v29.6/bitcoind.bin -uacomment=nicktee "$@"
