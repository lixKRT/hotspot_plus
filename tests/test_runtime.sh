#!/bin/sh
# Runtime helper tests. Sources lib/common.sh with a temporary data directory.

mask_pfx_24() {
    . "$ROOT/lib/common.sh"
    [ "$(pfx2mask_int 24)" = "4294967040" ]
}

mask_pfx_28() {
    . "$ROOT/lib/common.sh"
    [ "$(pfx2mask_int 28)" = "4294967280" ]
}

map_range() {
    . "$ROOT/lib/common.sh"
    cfg=$(( $(ip2int 192.168.42.1) & $(pfx2mask_int 24) ))
    act=$(( $(ip2int 192.168.99.1) & $(pfx2mask_int 24) ))
    [ "$(map_ip 192.168.42.50 "$cfg" "$act" 256)" = "192.168.99.50" ]
}

strict_ipv4() {
    . "$ROOT/lib/common.sh"
    is_ipv4 192.168.42.1 &&
        is_ipv4 0.0.0.0 &&
        is_ipv4 255.255.255.255 &&
        ! is_ipv4 192.168.042.1 &&
        ! is_ipv4 192.168.42.256 &&
        ! is_ipv4 192.168.42.1.5 &&
        ! is_ipv4 192.168.42 &&
        ! is_ipv4 '192.168.42.1;reboot'
}

private_subnet() {
    . "$ROOT/lib/common.sh"
    is_private_ipv4 10.1.2.3 &&
        is_private_ipv4 172.16.0.1 &&
        is_private_ipv4 172.31.255.254 &&
        is_private_ipv4 192.168.42.10 &&
        ! is_private_ipv4 172.32.0.1 &&
        ! is_private_ipv4 8.8.8.8
}

mkdir -p "$TMPROOT/data/run" "$TMPROOT/data/logs"

lease_stage_and_import() {
    . "$ROOT/lib/common.sh"
    _lst=$TMPROOT/lease-stage
    rm -rf "$_lst"; mkdir -p "$_lst/mod/bin" "$_lst/mod/lib" "$_lst/mod/webroot" "$_lst/data"
    cp "$ROOT/bin/hsp" "$_lst/mod/bin/hsp"
    cp "$ROOT/lib/common.sh" "$_lst/mod/lib/common.sh"
    printf '%s\n' 'aa:bb:cc:dd:ee:ff 192.168.42.10 phone' | \
        HSP_DATA="$_lst/data" sh "$_lst/mod/bin/hsp" lease stage "$_lst/mod/webroot/lease-import.conf" >/dev/null &&
        HSP_DATA="$_lst/data" sh "$_lst/mod/bin/hsp" lease import-file "$_lst/mod/webroot/lease-import.conf" >/dev/null &&
        grep -q '^aa:bb:cc:dd:ee:ff 192.168.42.10 phone$' "$_lst/data/leases.conf"
}

lease_stage_rejects_injection() {
    . "$ROOT/lib/common.sh"
    _lst=$TMPROOT/lease-stage-bad
    rm -rf "$_lst"; mkdir -p "$_lst/mod/bin" "$_lst/mod/lib" "$_lst/mod/webroot" "$_lst/data"
    cp "$ROOT/bin/hsp" "$_lst/mod/bin/hsp"
    cp "$ROOT/lib/common.sh" "$_lst/mod/lib/common.sh"
    ! printf '%s\n' 'aa:bb:cc:dd:ee:ff 192.168.42.10 ok' '$(touch /tmp/hsp-pwned)' | \
        HSP_DATA="$_lst/data" sh "$_lst/mod/bin/hsp" lease stage "$_lst/mod/webroot/lease-import.conf" >/dev/null 2>&1
}

# The WebUI (webroot/index.html) stages via `lease stage PATH import=<base64>`
# through the root bridge, then `lease import-file PATH`. This is the production
# path, so it must be covered directly rather than only via the stdin form.
lease_stage_import_arg_matches_webui_contract() {
    . "$ROOT/lib/common.sh"
    _lst=$TMPROOT/lease-stage-b64
    rm -rf "$_lst"; mkdir -p "$_lst/mod/bin" "$_lst/mod/lib" "$_lst/mod/webroot" "$_lst/data"
    cp "$ROOT/bin/hsp" "$_lst/mod/bin/hsp"
    cp "$ROOT/lib/common.sh" "$_lst/mod/lib/common.sh"
    _b64=$(printf '%s\n' 'aa:bb:cc:dd:ee:ff 192.168.42.10 phone' 'AA-BB-CC-DD-EE-00 192.168.42.11 laptop' | base64 | tr -d '\n')
    HSP_DATA="$_lst/data" sh "$_lst/mod/bin/hsp" lease stage "$_lst/mod/webroot/lease-import.conf" "import=$_b64" >/dev/null &&
        [ -s "$_lst/mod/webroot/lease-import.conf" ] &&
        ! [ -f "$_lst/data/leases.conf" ] &&
        HSP_DATA="$_lst/data" sh "$_lst/mod/bin/hsp" lease import-file "$_lst/mod/webroot/lease-import.conf" >/dev/null &&
        grep -qx 'aa:bb:cc:dd:ee:ff 192.168.42.10 phone' "$_lst/data/leases.conf" &&
        grep -qx 'aa:bb:cc:dd:ee:00 192.168.42.11 laptop' "$_lst/data/leases.conf" &&
        ! [ -f "$_lst/mod/webroot/lease-import.conf" ]
}

lease_stage_rejects_wrong_path() {
    . "$ROOT/lib/common.sh"
    _lst=$TMPROOT/lease-stage-path
    rm -rf "$_lst"; mkdir -p "$_lst/mod/bin" "$_lst/mod/lib" "$_lst/data"
    cp "$ROOT/bin/hsp" "$_lst/mod/bin/hsp"
    cp "$ROOT/lib/common.sh" "$_lst/mod/lib/common.sh"
    ! printf '%s\n' 'aa:bb:cc:dd:ee:ff 192.168.42.10 phone' | \
        HSP_DATA="$_lst/data" sh "$_lst/mod/bin/hsp" lease stage "$_lst/data/config.conf" >/dev/null 2>&1 &&
        ! [ -f "$_lst/data/config.conf" ]
}

run_case "prefix mask /24" mask_pfx_24
run_case "prefix mask /28" mask_pfx_28
run_case "private range mapping" map_range
run_case "lease stage and import" lease_stage_and_import
run_case "lease stage rejects injection" lease_stage_rejects_injection
run_case "lease stage import= matches the WebUI contract" lease_stage_import_arg_matches_webui_contract
run_case "lease stage refuses a path outside the fixed import file" lease_stage_rejects_wrong_path
run_case "strict IPv4 parsing" strict_ipv4
run_case "private IPv4 ranges" private_subnet
