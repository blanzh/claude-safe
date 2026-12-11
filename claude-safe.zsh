claude-safe() {
  local guard=/Library/PrivilegedHelperTools/com.claude-safe-team.pf
  local lock_id rc
  if [[ ! -f "$guard" || -L "$guard" || "$(/usr/bin/stat -f %u "$guard")" != 0 ]]; then
    printf '%s\n' 'Protection is not installed. Claude was not started.' >&2
    return 1
  fi
  if ! command -v claude >/dev/null; then
    printf '%s\n' 'The claude command was not found.' >&2
    return 1
  fi
  lock_id=$(/usr/bin/uuidgen) || return 1
  zmodload zsh/system || return 1
  /usr/bin/sudo "$guard" start "$lock_id" "${sysparams[pid]}" || return 1
  # always: release the lease even if Claude dies from SIGINT, which aborts the function in zsh.
  {
    command claude "$@"
    rc=$?
  } always {
    if ! /usr/bin/sudo "$guard" stop "$lock_id"; then
      printf '%s\n' 'The PF rule may still be active. After closing Claude, run sudo /Library/PrivilegedHelperTools/com.claude-safe-team.pf reset' >&2
      rc=1
    fi
  }
  return "$rc"
}
