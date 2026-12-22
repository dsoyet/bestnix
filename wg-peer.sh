#!/usr/bin/env bash
# Manage peers for the NixOS systemd-networkd WireGuard interface wg0.
set -euo pipefail
umask 077

IFACE=wg0
PEER_DIR=/etc/systemd/network/40-wg0.netdev.d
CLIENT_DIR=/var/lib/wireguard/clients
ENDPOINT=${WG_ENDPOINT:-47.116.79.40:51820}
ALLOWED_IPS="192.168.64.0/24, 172.21.0.0/20"

die() { echo "wg-peer: $*" >&2; exit 1; }
usage() {
    cat <<'EOF'
Usage:
  wg-peer add NAME 192.168.64.X
  wg-peer list
  wg-peer show NAME
  wg-peer qr NAME
  wg-peer remove NAME
  wg-peer status

Run as root. WG_ENDPOINT overrides the endpoint for new client files.
Client configuration files contain private keys. Keep them private.
EOF
}

valid_name() {
    [[ $1 =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]{0,14}$ ]] ||
        die "name must be 1-15 characters: letters, digits, underscore, hyphen"
}

valid_ip() {
    [[ $1 =~ ^192\.168\.64\.([1-9][0-9]{0,2})$ ]] ||
        die "expected an IPv4 address in 192.168.64.2-254"
    local n=${BASH_REMATCH[1]}
    (( n >= 2 && n <= 254 )) || die "address must be 192.168.64.2-254"
}

field() {
    sed -nE "s/^[[:space:]]*$2[[:space:]]*=[[:space:]]*//p" "$1"
}

# Check both persistent drop-ins and the live interface for an exact /32.
ip_in_use() {
    local ip="$1/32" file live
    for file in "$PEER_DIR"/*.conf; do
        field "$file" AllowedIPs | tr ', ' '\n\n' | grep -Fxq "$ip" && return 0
    done
    live=$(wg show "$IFACE" allowed-ips) || die "cannot read live peers"
    printf '%s\n' "$live" |
        awk -v ip="$ip" '{ gsub(/,/, " "); for (i=2;i<=NF;i++) if ($i==ip) found=1 } END { exit !found }'
}

has_peer() {
    wg show "$IFACE" peers | grep -Fxq "$1"
}

wait_peer() {
    local key="$1" i
    for ((i=0; i<20; i++)); do
        if has_peer "$key"; then return 0; fi
        sleep 0.25
    done
    return 1
}

add() {
    [[ $# == 2 ]] || die "usage: wg-peer add NAME IP"
    local name=$1 ip=$2 peer client private public server pt ct
    valid_name "$name"
    valid_ip "$ip"
    peer="$PEER_DIR/$name.conf"
    client="$CLIENT_DIR/$name.conf"
    [[ ! -e $peer && ! -L $peer && ! -e $client && ! -L $client ]] ||
        die "name already exists: $name"
    local live
    live=$(wg show "$IFACE" public-key) || die "interface $IFACE is not available"
    [[ $live =~ ^[A-Za-z0-9+/]{43}=$ ]] || die "interface has no valid public key"
    server=$live
    if ip_in_use "$ip"; then die "address already in use: $ip"; fi

    private=$(wg genkey)
    public=$(printf '%s\n' "$private" | wg pubkey)
    pt=$(mktemp "$PEER_DIR/.$name.XXXXXX")
    ct=$(mktemp "$CLIENT_DIR/.$name.XXXXXX")
    # Only publish complete configuration files.
    printf '[WireGuardPeer]\nPublicKey=%s\nAllowedIPs=%s/32\n' "$public" "$ip" > "$pt"
    chmod 644 "$pt"
    cat > "$ct" <<EOF
[Interface]
PrivateKey = $private
Address = $ip/32

[Peer]
PublicKey = $server
Endpoint = $ENDPOINT
AllowedIPs = $ALLOWED_IPS
PersistentKeepalive = 25
EOF
    chmod 600 "$ct"
    mv -- "$ct" "$client"
    mv -- "$pt" "$peer"
    if ! networkctl reload || ! wait_peer "$public"; then
        rm -f -- "$peer" "$client"
        networkctl reload || true
        wg set "$IFACE" peer "$public" remove || true
        die "peer activation failed; reverted new files, verify with wg-peer status"
    fi
    printf 'Added %s (%s/32)\nClient config: %s\n' "$name" "$ip" "$client"
}

list() {
    local file ip key
    printf '%-16s %s\n' NAME ADDRESS
    for file in "$PEER_DIR"/*.conf; do
        key=$(field "$file" PublicKey)
        ip=$(field "$file" AllowedIPs)
        if [[ -n $key && -n $ip ]]; then
            printf '%-16s %s\n' "$(basename "$file" .conf)" "$ip"
        fi
    done
}

show() {
    [[ $# == 1 ]] || die "usage: wg-peer show NAME"
    valid_name "$1"
    [[ -f $CLIENT_DIR/$1.conf ]] || die "client not found: $1"
    cat -- "$CLIENT_DIR/$1.conf"
}

qr() {
    [[ $# == 1 ]] || die "usage: wg-peer qr NAME"
    valid_name "$1"
    [[ -f $CLIENT_DIR/$1.conf ]] || die "client not found: $1"
    command -v qrencode >/dev/null || die "qrencode is not installed"
    qrencode -t ANSIUTF8 < "$CLIENT_DIR/$1.conf"
}

remove() {
    [[ $# == 1 ]] || die "usage: wg-peer remove NAME"
    valid_name "$1"
    local name=$1 peer="$PEER_DIR/$1.conf" client="$CLIENT_DIR/$1.conf" key backup
    [[ -f $peer ]] || die "peer not found: $name"
    key=$(field "$peer" PublicKey)
    [[ $key =~ ^[A-Za-z0-9+/]{43}=$ ]] || die "invalid peer public key"
    wg show "$IFACE" public-key >/dev/null || die "interface $IFACE is not available"
    backup=$(mktemp "$PEER_DIR/.$name.removed.XXXXXX")
    mv -- "$peer" "$backup"
    # Delete from the saved config first, then revoke the live peer too.
    if ! networkctl reload ||
       ! wg set "$IFACE" peer "$key" remove ||
       has_peer "$key"; then
        mv -- "$backup" "$peer"
        networkctl reload || true
        die "revocation could not be verified; restored saved peer, check status"
    fi
    rm -f -- "$backup" "$client"
    printf 'Removed %s\n' "$name"
}

case ${1:-} in
    ''|-h|--help|help) usage; exit 0 ;;
    add|list|show|qr|remove|status) ;;
    *) usage >&2; exit 1 ;;
esac
(( EUID == 0 )) || die "run as root (sudo wg-peer ...)"

# Serialize management commands, including reads of generated client files.
exec 9>/run/lock/wg-peer.lock
flock -x 9
install -d -m 755 "$PEER_DIR"
install -d -m 700 "$CLIENT_DIR"
shopt -s nullglob

cmd=$1
shift
case "$cmd" in
    add) add "$@" ;;
    list) [[ $# == 0 ]] || die "usage: wg-peer list"; list ;;
    show) show "$@" ;;
    qr) qr "$@" ;;
    remove) remove "$@" ;;
    status) [[ $# == 0 ]] || die "usage: wg-peer status"; wg show "$IFACE" ;;
esac
