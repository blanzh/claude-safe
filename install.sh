#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077
cd -- "$(dirname -- "$0")"
fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ "$(uname -s)" == Darwin ]] || fail 'This installer requires macOS.'
[[ $EUID -ne 0 ]] || fail 'Run bash install.sh without sudo. The installer will request administrator privileges for the helper.'
[[ -t 0 ]] || fail 'Run the installer in a local Terminal session.'
[[ ! -d /private/var/run/claude-safe-team && ! -d /private/var/run/claude-safe-pf ]] ||
    fail 'Protection is already active. Close all Claude sessions before installing.'
[[ ! -e /Library/PrivilegedHelperTools/com.claude-safe.pf ]] ||
    fail 'Another version of claude-safe is installed on this Mac. Review its settings and remove it before installing this version.'
if [[ $# == 0 ]]; then
    read -r -p 'VPN endpoint IPv4: ' vpn
    read -r -p 'VPN endpoint port: ' port
    read -r -p 'VPN transport (udp or tcp): ' proto
    read -r -p 'Expected exit IPv4 [same as endpoint]: ' external
    set -- "$vpn" "$port" "$proto" "${external:-$vpn}"
fi
[[ $# == 4 ]] || fail 'Usage: bash install.sh [VPN_IPV4 VPN_PORT udp|tcp EXIT_IPV4]'
work=$(mktemp -d /tmp/claude-safe-install.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
cp configure.sh pf-helper.sh.in check-ip.sh.in "$work/"
/bin/bash "$work/configure.sh" "$@"
zrc="${ZDOTDIR:-$HOME}/.zshrc"
settings="$HOME/.claude/settings.json"
source_line='source "$HOME/.local/share/claude-safe/claude-safe.zsh"'
for f in "$zrc" "$settings"; do
    [[ ! -L "$f" && ( ! -e "$f" || -f "$f" ) ]] || fail "Refusing to replace a symlink or non-regular file: $f"
done
if [[ -f "$settings" ]]; then
    cp "$settings" "$work/settings.before"
    /usr/bin/perl merge-hook.pl hooks.example.json "$work/settings.before" > "$work/settings.json"
else
    /usr/bin/perl merge-hook.pl hooks.example.json > "$work/settings.json"
fi
if [[ -f "$zrc" ]]; then cp "$zrc" "$work/zshrc.before"; fi
if [[ -f "$work/zshrc.before" ]]; then cp "$work/zshrc.before" "$work/zshrc"; else : > "$work/zshrc"; fi
if ! grep -Fxq "$source_line" "$work/zshrc"; then
    printf '\n%s\n' "$source_line" >> "$work/zshrc"
fi
/bin/zsh -n "$work/zshrc" || fail 'Installation canceled because .zshrc contains a syntax error.'
printf '%s\n' 'Review the helper script before installing it with root privileges:' "$work/build/pf-helper.sh"
printf '%s\n' 'The installer will back up your configuration and add a hook. Network rules will stay unchanged during installation.'
read -r -p 'Continue with installation? [y/N] ' answer
[[ "$answer" == y || "$answer" == Y ]] || fail 'Installation canceled.'
still_same() {
    if [[ -f "$2" ]]; then [[ ! -L "$1" && -f "$1" ]] && cmp -s "$1" "$2";
    else [[ ! -e "$1" && ! -L "$1" ]]; fi
}
still_same "$settings" "$work/settings.before" && still_same "$zrc" "$work/zshrc.before" ||
    fail 'Configuration files changed during installation. Run the installer again.'
if [[ ! -d /Library/PrivilegedHelperTools ]]; then
    /usr/bin/sudo /usr/bin/install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools
fi
/usr/bin/sudo /usr/bin/install -o root -g wheel -m 700 "$work/build/pf-helper.sh" /Library/PrivilegedHelperTools/com.claude-safe-team.pf
still_same "$settings" "$work/settings.before" && still_same "$zrc" "$work/zshrc.before" ||
    fail 'The helper was installed, but configuration files changed during installation. Run the installer again.'
backups="$HOME/.local/share/claude-safe/backups"
mkdir -p "$HOME/.claude/hooks" "$backups" "$(dirname "$zrc")"
backup=$(mktemp -d "$backups/install.XXXXXXXX")
[[ ! -f "$work/settings.before" ]] || cp "$work/settings.before" "$backup/settings.json"
[[ ! -f "$work/zshrc.before" ]] || cp "$work/zshrc.before" "$backup/zshrc"
atomic_install() (
    set -e
    local staging
    [[ ! -L "$2" && ( ! -e "$2" || -f "$2" ) ]] || fail "Refusing to replace a symlink or non-regular file: $2"
    staging=$(mktemp "$(dirname "$2")/.claude-safe.XXXXXXXX")
    trap 'rm -f -- "$staging"' EXIT
    /usr/bin/install -m "$3" "$1" "$staging"
    /bin/mv -f -- "$staging" "$2"
)
atomic_install claude-safe.zsh "$HOME/.local/share/claude-safe/claude-safe.zsh" 600
atomic_install "$work/build/check-ip.sh" "$HOME/.claude/hooks/claude-safe-check-ip.sh" 700
if ! cmp -s "$work/zshrc" "$zrc"; then
    mode=600
    if [[ -f "$zrc" ]]; then mode=$(/usr/bin/stat -f %Lp "$zrc"); fi
    atomic_install "$work/zshrc" "$zrc" "$mode"
fi
if ! cmp -s "$work/settings.json" "$settings"; then atomic_install "$work/settings.json" "$settings" 600; fi
printf 'Installation complete. Backups: %s\n' "$backup"
printf '%s\n' 'Connect your VPN, open a new Terminal tab and run claude-safe.'
