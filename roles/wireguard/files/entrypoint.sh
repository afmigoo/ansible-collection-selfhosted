#!/bin/sh
# Sets up wg0 from /etc/wireguard in the container's own network namespace, then waits; the namespace and wg0 go away with
# the container. WIREGUARD_ADDRESS is the server's address with the VPN's prefix
set -eu

ip link add wg0 type wireguard
wg setconf wg0 /etc/wireguard/wg0.conf
wg set wg0 private-key /etc/wireguard/private.key
ip address add "$WIREGUARD_ADDRESS" dev wg0
ip link set wg0 up

gateway=$(ip -4 route show default | awk '{ print $3; exit }')
if [ -z "$gateway" ]; then
	echo "No default IPv4 route in the container, so no way to the host" >&2
	exit 1
fi
nft -D gateway="$gateway" -f /etc/wireguard/nftables.nft
echo "wg0 up on $WIREGUARD_ADDRESS, the host's 127.0.0.1 through $gateway"

trap 'exit 0' TERM INT
while :; do
	sleep 3600 &
	wait $! || true
done
