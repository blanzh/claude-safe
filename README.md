# claude-safe for macOS

[Русская инструкция](README.ru.md)

**A VPN kill switch for Claude Code.** If the tunnel drops, the Mac goes offline. Claude does not quietly switch to the open network.

## The problem

You've set things up so Claude Code reaches the internet only through a VPN. Maybe it's company policy, maybe you're on public Wi-Fi, or maybe you need a predictable exit IP. Then this happens:

- 📶 **The VPN drops silently.** Wi-Fi switches networks, the laptop wakes from sleep, or the VPN client crashes. macOS sends traffic over the regular connection without warning you.
- 🤖 **Claude keeps working.** An agent session can run unattended for many minutes, reading files, sending context and running commands. You won't notice that its traffic left the tunnel until it's too late.
- 🔌 **VPN-app kill switches don't cover everything.** Many clients have none, some protect only their own protocol, and some stop protecting when the app itself crashes.

## The fix

`claude-safe` is a drop-in wrapper around `claude`. It turns on a temporary macOS PF firewall rule for the length of the session:

- ✅ Only the VPN tunnel and your VPN endpoint are allowed. Everything else is dropped, including direct DNS and IPv6.
- ✅ Before Claude starts, it checks that the public IP matches the exit IP you expect. If it doesn't, Claude does not start.
- ✅ An optional per-prompt hook checks the route and IP before every prompt is sent.
- ✅ The rule exists only while a `claude-safe` session is open. Several tabs share one rule, and the last one to exit removes it.
- ✅ It works with any VPN client and needs no daemons. It is a few hundred lines of bash you can read before running with `sudo`.

```text
claude-safe  →  PF: allow utun + VPN endpoint, block the rest  →  IP check  →  claude
   exit      →  rule removed (when no other protected tabs remain)
```

The rule applies to **the whole Mac** while any `claude-safe` session is open.

This works with a full-tunnel VPN that routes IPv4 and DNS through macOS `utun` and connects to one known IPv4 address, port and transport (UDP or TCP). A proxy without a system tunnel, a split tunnel, or a VPN that needs multiple changing endpoints is not supported. Use your VPN and Claude Code only where authorized.

## 1. Find your VPN settings

You need macOS, zsh, Claude Code on your PATH, and a local administrator account. Use Terminal on the Mac, **not SSH**. First launch clears existing PF connection states and may interrupt calls and connections.

Get these four values from your VPN configuration:

| Value | What to enter |
| --- | --- |
| VPN endpoint IPv4 | The address your VPN client dials, not its internal gateway |
| VPN endpoint port | The port your client dials |
| Transport | `udp` or `tcp`, as configured in the VPN profile |
| Expected exit IPv4 | The stable public IPv4 you expect traffic to use through the tunnel |

The endpoint and exit IP may differ. With the VPN connected, check the route and observed exit from Terminal:

```sh
/sbin/route -n get -inet 1.1.1.1
/usr/bin/curl -q -4fsS --noproxy '*' --max-time 8 https://api.ipify.org; echo
```

Look for `interface: utun…`. Compare the displayed IP with the expected exit from your provider; don't just accept whatever address appears. The check contacts ipify and exposes the IP of that connection to it.

## 2. Install

Clone or download this repository, open its folder in Terminal, and run:

```sh
/bin/bash install.sh
```

Enter the four values, review the generated PF helper, and approve installation. `sudo` installs the root-owned helper. The installer backs up changes to `.zshrc` and Claude settings under `~/.local/share/claude-safe/backups/` and adds the prompt hook without replacing unrelated settings. It does not activate PF or start Claude. If it detects an earlier incompatible setup, remove that setup using its own instructions before continuing; do not stack two guards.

## 3. Run and check

1. Connect the VPN, open a new Terminal tab and run `claude-safe` (or `claude-safe -c` to continue the last session). The wrapper should confirm protection before launching Claude. Multiple protected tabs share one rule set; the last normal exit removes it, ignoring tabs that were closed without exiting Claude (unless a Claude process is still running).
2. On a disposable test session **without submitting prompts**, disconnect the VPN. In a separate tab run the command below. It should fail with no response. If it returns a response, close Claude and don't rely on the guard. Repeat from the local Mac's network setups you actually use.
3. Exit Claude with `/exit`, reconnect the VPN and start a fresh protected session. The tunnel interface can change on reconnect.

```sh
/usr/bin/curl -q -4fsS --noproxy '*' --max-time 5 https://1.1.1.1/cdn-cgi/trace
```

### Scope and limits

During a protected session, direct internet traffic is blocked except the configured VPN endpoint and DHCP. Loopback is allowed. External IPv6 and direct LAN traffic (including SSH) are blocked by default. IP checks use Cloudflare and ipify; neither receives prompts. The optional `UserPromptSubmit` hook checks the route to the standard Anthropic API and the external IPv4. It does not guard other network activity or replace PF. The wrapper only arms PF when launched as `claude-safe`, not by plain `claude` or an IDE launch. Claude still sends selected context and prompts to the configured model provider. Other firewalls or privileged apps can interfere: verify the VPN-drop test and don't assume universal compatibility.

## Manual installation

Use these steps instead of the installer. Exit all Claude sessions first. If another claude-safe is installed, remove it following its own instructions before proceeding. When updating this same version, reload the shell afterwards and make a backup of any installed helper or hook you want to keep.

1. **Generate the helper and hook.** Replace **all four** sample values; these example IPs are reserved for documentation. The command creates a local `build/` folder and makes no system changes. Move an old `build/` aside if it exists.

   ```sh
   /bin/bash configure.sh 192.0.2.10 51820 udp 192.0.2.20
   less build/pf-helper.sh
   ```

2. **Install the reviewed PF helper.** It runs as root, so install it to a root-owned location. The helper is installed here, not run.

   ```sh
   sudo /usr/bin/install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools
   sudo /usr/bin/install -o root -g wheel -m 700 build/pf-helper.sh /Library/PrivilegedHelperTools/com.claude-safe-team.pf
   ```

3. **Copy the wrapper and prompt hook** to stable paths under your home directory.

   ```sh
   mkdir -p "$HOME/.local/share/claude-safe" "$HOME/.claude/hooks"
   /usr/bin/install -m 600 claude-safe.zsh "$HOME/.local/share/claude-safe/claude-safe.zsh"
   /usr/bin/install -m 700 build/check-ip.sh "$HOME/.claude/hooks/claude-safe-check-ip.sh"
   ```

4. **Load the wrapper in zsh.** Back up `~/.zshrc` if it exists, then add this line **once** at the end. If you use `ZDOTDIR`, edit `$ZDOTDIR/.zshrc` instead.

   ```zsh
   source "$HOME/.local/share/claude-safe/claude-safe.zsh"
   ```

5. **Enable the optional per-prompt guard.** Back up `~/.claude/settings.json` if it exists. If it doesn't exist, use `hooks.example.json` as the new file. Otherwise append the entry from its `hooks.UserPromptSubmit` array to your existing array (create the keys if missing); keep all other settings. Remove only an earlier equivalent `check-ip.sh` hook if it conflicts. See [Claude Code's hook reference](https://code.claude.com/docs/en/hooks#userpromptsubmit).

   ```sh
   /usr/bin/perl -MJSON::PP -0777 -ne 'decode_json($_)' "$HOME/.claude/settings.json"
   ```

   If the syntax check reports an error, fix the JSON before restarting Claude.

6. **Open a new Terminal tab and test.** Connect the VPN and follow [Run and check](#3-run-and-check). Without restarting Terminal, `source "${ZDOTDIR:-$HOME}/.zshrc"` also loads the wrapper.

## Recovery and removal

If protection remains after a crash, close all Claude processes and stale protected Terminal tabs, then run from a fresh local tab:

```sh
sudo /Library/PrivilegedHelperTools/com.claude-safe-team.pf reset
```

This clears this project's rule, not the global PF ruleset. After a successful reset, to uninstall remove the exact `source` line and just the hook entry you added, then remove the installed files:

```sh
sudo rm /Library/PrivilegedHelperTools/com.claude-safe-team.pf
rm "$HOME/.local/share/claude-safe/claude-safe.zsh" "$HOME/.claude/hooks/claude-safe-check-ip.sh"
```

If IP checks time out, verify the endpoint, port, transport and tunnel DNS. Do not allow direct DNS or internet traffic just to make the check pass.

## Local checks

`/bin/bash tests/smoke.sh` validates the generated TCP/UDP configurations, rejects invalid inputs and checks that hook installation preserves existing JSON. It does not change PF or install anything.
