#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
root=$(cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/claude-safe-test.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

reject() {
    if "$@" >"$tmp/rejected.log" 2>&1; then
        printf 'Unexpected success: %s\n' "$*" >&2
        exit 1
    fi
}

for protocol in udp tcp; do
    mkdir "$tmp/$protocol"
    cp "$root"/{configure.sh,pf-helper.sh.in,check-ip.sh.in} "$tmp/$protocol/"
    helper="$tmp/$protocol/build/pf-helper.sh"
    hook="$tmp/$protocol/build/check-ip.sh"
    conf="$tmp/$protocol/configure.sh"
    reject /bin/bash "$conf" 192.0.2.999 51820 "$protocol" 192.0.2.20
    reject /bin/bash "$conf" 192.0.2.10 0 "$protocol" 192.0.2.20
    reject /bin/bash "$conf" 192.0.2.10 65536 "$protocol" 192.0.2.20
    reject /bin/bash "$conf" 192.0.2.10 51820 'udp; false' 192.0.2.20
    reject /bin/bash "$conf" 192.0.2.10 51820 "$protocol" 192.0.02.20
    /bin/bash "$conf" 192.0.2.10 51820 "$protocol" 192.0.2.20
    reject /bin/bash "$conf" 192.0.2.99 51820 "$protocol" 192.0.2.20
    grep -Fxq 'endpoint=192.0.2.10' "$helper"
    grep -Fxq 'port=51820' "$helper"
    grep -Fxq "proto=$protocol" "$helper"
    grep -Fxq 'ALLOWED_IP="192.0.2.20"' "$hook"
    /bin/bash -n "$helper"
    /bin/bash -n "$hook"
    # Check the generated PF grammar without loading it or touching live states.
    /usr/bin/awk '/^pass quick on lo0 /,/^block drop out quick all$/' "$helper" |
        /usr/bin/sed -e 's/[$]iface/utun999/g' -e 's/[$]endpoint/192.0.2.10/g' \
            -e 's/[$]port/51820/g' -e "s/[$]proto/$protocol/g" > "$tmp/pf.rules"
    test -s "$tmp/pf.rules"
    grep -Fq "proto $protocol from any to 192.0.2.10 port 51820" "$tmp/pf.rules"
    /sbin/pfctl -n -a com.apple/claude-safe-validate -f "$tmp/pf.rules" >/dev/null 2>"$tmp/pf.log" ||
        { cat "$tmp/pf.log" >&2; exit 1; }
done

/bin/bash -n "$root/install.sh"
/bin/zsh -n "$root/claude-safe.zsh"

cat > "$tmp/settings.json" <<'JSON'
{"example":false,"hooks":{"SessionStart":[],"UserPromptSubmit":[{"hooks":[{"type":"command","command":"echo hello"}]}]}}
JSON
/usr/bin/perl "$root/merge-hook.pl" "$root/hooks.example.json" "$tmp/settings.json" > "$tmp/merged.json"
/usr/bin/perl "$root/merge-hook.pl" "$root/hooks.example.json" "$tmp/merged.json" > "$tmp/merged-again.json"
cmp "$tmp/merged.json" "$tmp/merged-again.json"
/usr/bin/perl -MJSON::PP -0777 -ne '
  my $obj = decode_json($_);
  die "Existing settings lost\n" unless exists($obj->{example}) && !$obj->{example} && ref($obj->{hooks}{SessionStart}) eq "ARRAY";
  my $entries = $obj->{hooks}{UserPromptSubmit};
  die "Incorrect merge\n" unless @$entries == 2 && $entries->[0]{hooks}[0]{command} eq "echo hello"
    && $entries->[1]{hooks}[0]{command} =~ m{/claude-safe-check-ip\.sh};
' "$tmp/merged.json"
printf '%s\n' '{"hooks":{"UserPromptSubmit":[{"hooks":[{"type":"command","command":"/bin/bash /tmp/check-ip.sh"}]}]}}' > "$tmp/old.json"
reject /usr/bin/perl "$root/merge-hook.pl" "$root/hooks.example.json" "$tmp/old.json"
printf '%s\n' '{bad json' > "$tmp/bad.json"
reject /usr/bin/perl "$root/merge-hook.pl" "$root/hooks.example.json" "$tmp/bad.json"

cat > "$tmp/fake-route" <<'MOCK'
#!/bin/bash
if [[ "${4:-}" == api.anthropic.com ]]; then
    printf 'interface: %s\n' "${TEST_API_IFACE:-utun9}"
else
    printf 'interface: %s\n' "${TEST_PROBE_IFACE:-utun9}"
fi
MOCK
cat > "$tmp/fake-curl" <<'MOCK'
#!/bin/bash
[[ "${TEST_OFFLINE:-0}" == 0 ]] || exit 28
printf '%s\n' "${TEST_IP:-192.0.2.20}"
MOCK
chmod 700 "$tmp"/fake-*
sed -e "s|/sbin/route|$tmp/fake-route|g" -e "s|/usr/bin/curl|$tmp/fake-curl|g" \
    "$tmp/udp/build/check-ip.sh" > "$tmp/mock-hook.sh"
/bin/bash "$tmp/mock-hook.sh"
TEST_API_IFACE=en0 reject /bin/bash "$tmp/mock-hook.sh"
TEST_PROBE_IFACE=utun10 reject /bin/bash "$tmp/mock-hook.sh"
TEST_IP=192.0.2.21 reject /bin/bash "$tmp/mock-hook.sh"
TEST_OFFLINE=1 reject /bin/bash "$tmp/mock-hook.sh"

# stop: stale leases from closed tabs must not keep protection forever.
printf '#!/bin/bash\nexit "${TEST_PGREP:-1}"\n' > "$tmp/fake-pgrep"
chmod 700 "$tmp/fake-pgrep"
sed -e "s|^PF=.*|PF=/usr/bin/true|" -e "s|^state=.*|state=$tmp/state|" -e '/EUID == 0/d' \
    -e "s|/usr/bin/pgrep|$tmp/fake-pgrep|g" "$tmp/udp/build/pf-helper.sh" > "$tmp/mock-helper.sh"
me=11111111-1111-1111-1111-111111111111
( : ) & dead=$!; wait
lease_state() { rm -rf "$tmp/state"; mkdir "$tmp/state"; echo $$ > "$tmp/state/session.$me"; echo "$1" > "$tmp/state/session.other"; }
lease_state "$dead"; /bin/bash "$tmp/mock-helper.sh" stop "$me" 2>/dev/null; test ! -d "$tmp/state"
lease_state $$; /bin/bash "$tmp/mock-helper.sh" stop "$me" 2>/dev/null; test -f "$tmp/state/session.other"
lease_state "$dead"; TEST_PGREP=0 reject /bin/bash "$tmp/mock-helper.sh" stop "$me"; test -f "$tmp/state/session.other"

printf '%s\n' 'Smoke tests passed (no installer, live requests or active PF).'
