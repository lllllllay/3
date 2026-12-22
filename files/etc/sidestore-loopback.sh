#!/bin/sh
nft delete table inet sideloop 2>/dev/null
nft -f /etc/sidestore-loopback.nft
