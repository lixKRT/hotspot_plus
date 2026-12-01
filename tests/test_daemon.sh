#!/bin/sh
# Offline daemon-control checks. Temporary MODDIR/HSP_DATA with a slow-starting
# stand-in watcher, no device and no real hotspot.

PYTHON=$(command -v python3 2>/dev/null || command -v python 2>/dev/null)

_dm_env() { # name -> temp MODDIR + DATA
    _dm=$TMPROOT/daemon-$1
    rm -rf "$_dm"
    mkdir -p "$_dm/mod/bin" "$_dm/mod/lib" "$_dm/mod/defaults" \
        "$_dm/data/run" "$_dm/data/logs" "$_dm/fake"
    cp "$ROOT/bin/hsp" "$_dm/mod/bin/"
    cp "$ROOT/lib/common.sh" "$_dm/mod/lib/"
    cp "$ROOT/module.prop" "$_dm/mod/"
    cp "$ROOT/defaults/"* "$_dm/mod/defaults/"
    cp "$ROOT/bin/hsctl.jar" "$_dm/mod/bin/hsctl.jar" 2>/dev/null
    # Slow stand-in for the watcher: the real daemon scans /proc (hundreds of ms on
    # device) before it records its pidfile, so readiness takes longer than 1s.
    cat > "$_dm/mod/bin/hspd" <<'EOF'
#!/bin/sh
MODDIR=${0%/*}; MODDIR=${MODDIR%/bin}
. "$MODDIR/lib/common.sh"
sleep "${HSP_TEST_SLOW_DAEMON_SECS:-2}"
echo $$ > "$RUN/hspd.pid"
log "daemon start (pid $$) test-stub"
while :; do sleep 1; done
EOF
    chmod +x "$_dm/mod/bin/hspd"
}

_dm_fakes() {
    cat > "$_dm/fake/getprop" <<'EOF'
#!/bin/sh
exit 0
EOF
    cat > "$_dm/fake/busybox" <<'EOF'
#!/bin/sh
[ "$1" = --list ] && { printf 'flock\nsetsid\n'; exit 0; }
[ "$1" = sh ] && shift && exec sh "$@"
exit 0
EOF
    chmod +x "$_dm/fake/getprop" "$_dm/fake/busybox"
    cat > "$_dm/data/config.conf" <<'EOF'
FIXED_GATEWAY="0"
DHCP_ENABLE="0"
ENFORCE_GATEWAY="0"
AUTO_START="0"
AP_IFACE="wlan2"
POLL_INTERVAL="1"
EOF
}

_dm_run() { # [VAR=value ...] -- hsp args...
    _envs=
    while [ $# -gt 0 ] && [ "$1" != "--" ]; do _envs="$_envs $1"; shift; done
    [ "$1" = "--" ] && shift
    # shellcheck disable=SC2086
    env PATH="$_dm/fake:$PATH" MODDIR="$_dm/mod" HSP_DATA="$_dm/data" \
        HSP_BUSYBOX="$_dm/fake/busybox" $_envs sh "$_dm/mod/bin/hsp" "$@"
}

_dm_pid() { cat "$_dm/data/run/hspd.pid" 2>/dev/null; }

_dm_cleanup() {
    for _p in $(_dm_pid); do kill "$_p" 2>/dev/null; done
    rm -f "$_dm/data/run/hspd.pid"
}

daemon_start_waits_for_a_slow_daemon() {
    _dm_env slow || return 1
    _dm_fakes
    # Old code slept a fixed 1s and then reported "启动失败" while the daemon was
    # still starting; DHCP never got a chance because callers retried/restarted.
    _dm_run HSP_TEST_SLOW_DAEMON_SECS=2 HSP_DAEMON_READY_WAIT=5 -- daemon start > "$_dm/out" 2>&1
    _out=$(cat "$_dm/out")
    _dm_cleanup
    case "$_out" in
        *守护进程已启动*) ;;
        *) echo "expected success, got: $_out" >&2; return 1 ;;
    esac
    case "$_out" in *启动失败*) echo "false failure reported: $_out" >&2; return 1 ;; esac
}

daemon_start_reports_a_dead_daemon() {
    _dm_env dead || return 1
    _dm_fakes
    # The stand-in exits before recording itself: a genuine failure must stay visible.
    cat > "$_dm/mod/bin/hspd" <<'EOF'
#!/bin/sh
MODDIR=${0%/*}; MODDIR=${MODDIR%/bin}
. "$MODDIR/lib/common.sh"
log "daemon start (pid $$) test-stub (dies immediately)"
exit 1
EOF
    chmod +x "$_dm/mod/bin/hspd"
    _dm_run HSP_DAEMON_READY_WAIT=2 -- daemon start > "$_dm/out" 2>&1
    _rc=$?
    _out=$(cat "$_dm/out")
    _dm_cleanup
    case "$_out" in *启动失败*) ;; *) echo "expected a visible failure, got: $_out" >&2; return 1 ;; esac
    # Callers (service.sh, scripts, automation) must be able to detect a real failure.
    [ "$_rc" -ne 0 ] || { echo "expected non-zero exit on failure, got $_rc" >&2; return 1; }
}

daemon_pids_ignores_its_own_scanner_subshell() {
    _dm_env scan || return 1
    _dm_fakes
    # The daemon runs `for _p in $(daemon_pids)`. Command substitution forks an
    # interpreter that inherits the daemon's argv; matching it made the daemon
    # "replace" (kill) its own scanner on every start.
    cat > "$_dm/mod/bin/hspd" <<'EOF'
#!/bin/sh
MODDIR=${0%/*}; MODDIR=${MODDIR%/bin}
. "$MODDIR/lib/common.sh"
export MODDIR HSP_DATA HSP_BUSYBOX PATH
_found=""
for _p in $(daemon_pids); do
    [ "$_p" = "$$" ] && continue
    _found="$_found $_p"
done
echo "scanner_saw=[${_found# }]"
echo $$ > "$RUN/hspd.pid"
while :; do sleep 1; done
EOF
    chmod +x "$_dm/mod/bin/hspd"
    ( cd "$_dm" && env PATH="$_dm/fake:$PATH" MODDIR="$_dm/mod" HSP_DATA="$_dm/data" \
        HSP_BUSYBOX="$_dm/fake/busybox" setsid sh "$_dm/mod/bin/hspd" > "$_dm/scan.out" 2>&1 < /dev/null & )
    _i=0
    while [ "$_i" -lt 40 ]; do
        grep -q 'scanner_saw=' "$_dm/scan.out" 2>/dev/null && break
        sleep 0.1
        _i=$((_i + 1))
    done
    _dm_cleanup
    grep -q 'scanner_saw=\[\]' "$_dm/scan.out" 2>/dev/null || {
        echo "daemon_pids matched its own subshell: $(cat "$_dm/scan.out")" >&2
        return 1
    }
}

run_case "daemon start waits for a slow daemon" daemon_start_waits_for_a_slow_daemon
run_case "daemon start reports a dead daemon" daemon_start_reports_a_dead_daemon
run_case "daemon_pids ignores its own scanner subshell" daemon_pids_ignores_its_own_scanner_subshell
