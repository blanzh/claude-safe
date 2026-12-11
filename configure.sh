#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077
cd -- "$(dirname -- "$0")"
fail() { printf '%s\n' "$*" >&2; exit 1; }
valid_ipv4() {
  local octet
  local IFS=.
  [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
  for octet in $1; do
    [[ "$octet" == 0 || "$octet" != 0* ]] && (( 10#$octet <= 255 )) || return 1
  done
}
[[ $# == 4 ]] || fail 'Usage: bash configure.sh VPN_IPV4 VPN_PORT udp|tcp EXIT_IPV4'
[[ "$3" == udp || "$3" == tcp ]] || fail 'VPN transport must be udp or tcp.'
valid_ipv4 "$1" && valid_ipv4 "$4" || fail 'VPN and exit addresses must be IPv4 literals.'
[[ "$2" =~ ^[1-9][0-9]{0,4}$ ]] && (( 10#$2 <= 65535 )) || fail 'VPN port must be 1–65535.'
[[ ! -e build && ! -L build ]] || fail 'build already exists. Move it before configuring again.'
tmp=$(mktemp -d ./build.XXXXXXXX)
trap 'rm -rf -- "$tmp"' EXIT
sed -e "s/@VPN_IPV4@/$1/g" -e "s/@VPN_PORT@/$2/g" -e "s/@VPN_PROTOCOL@/$3/g" -e "s/@EXIT_IPV4@/$4/g" pf-helper.sh.in > "$tmp/pf-helper.sh"
sed -e "s/@EXIT_IPV4@/$4/g" check-ip.sh.in > "$tmp/check-ip.sh"
bash -n "$tmp/pf-helper.sh"
bash -n "$tmp/check-ip.sh"
chmod 700 "$tmp/"*.sh
mv -- "$tmp" build
printf '%s\n' 'Generated build/pf-helper.sh and build/check-ip.sh.'
