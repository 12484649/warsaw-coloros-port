#!/usr/bin/env bash
# Developer-run device reads only. This script is not part of host test execution.
set -euo pipefail
stock_apk=''
apksigner_bin='apksigner'
service_action=''
while (($#)); do
    case "$1" in
        --stock-apk|--apksigner|--service-action)
            if (($# < 2)); then echo 'FAIL: missing option value'; exit 2; fi
            case "$1" in
                --stock-apk) stock_apk=$2 ;;
                --apksigner) apksigner_bin=$2 ;;
                --service-action) service_action=$2 ;;
            esac
            shift 2 ;;
        --help)
            echo 'Usage: bash scripts/diagnose_soter_readonly.sh [--stock-apk OFFICIAL_SOTER_APK] [--apksigner SDK_APKSIGNER] [--service-action STOCK_MANIFEST_ACTION]'
            echo 'Requires one authorized USB device. No device enumeration or raw diagnostic dumps.'
            exit 0 ;;
        *) echo 'FAIL: unsupported option'; exit 2 ;;
    esac
done
if [[ -n "$service_action" && ! "$service_action" =~ ^[A-Za-z][A-Za-z0-9_.]+$ ]]; then
    echo 'FAIL: invalid manifest action'; exit 2
fi
if ! command -v adb >/dev/null 2>&1; then echo 'FAIL: adb unavailable'; exit 2; fi
# Suppress transport diagnostics, which may contain connection identifiers.
unset ADB_TRACE
read_device() {
adb -d shell sh -s -- "$service_action" 2>/dev/null <<'DEVICE_READS'
state=$(getenforce 2>/dev/null)
case "$state" in Enforcing|Permissive|Disabled) echo "selinux=$state" ;; *) echo 'selinux=UNKNOWN' ;; esac
if pidof soterd >/dev/null 2>&1; then echo 'soterd_process=PRESENT'; else echo 'soterd_process=MISSING_OR_UNAVAILABLE'; fi
state=$(getprop init.svc.soterd 2>/dev/null)
case "$state" in running|stopped|restarting|stopping) echo "soterd_init=$state" ;; *) echo 'soterd_init=UNKNOWN' ;; esac
if interfaces=$(lshal 2>/dev/null); then
    case "$interfaces" in *vendor.xiaomi.hardware.soterservice@1.0*) echo 'soter_hal=PRESENT' ;; *) echo 'soter_hal=MISSING' ;; esac
else echo 'soter_hal=UNKNOWN'; fi
paths=$(pm path com.tencent.soter.soterserver 2>/dev/null)
case "$paths" in
    package:/product/app/SoterService/SoterService.apk|package:/system_ext/app/SoterService/SoterService.apk)
        apk=${paths#package:}
        echo "soter_path=$apk"
        digest=$(sha256sum "$apk" 2>/dev/null)
        digest=${digest%% *}
        case "$digest" in ''|*[!0-9a-fA-F]*) echo 'apk_sha256=UNKNOWN' ;; *)
            if [ "${#digest}" = 64 ]; then echo "apk_sha256=$digest"; else echo 'apk_sha256=UNKNOWN'; fi ;;
        esac ;;
    *) echo 'soter_path=UNKNOWN_REVIEW_LOCALLY'; echo 'apk_sha256=UNKNOWN' ;;
esac
if info=$(dumpsys package com.tencent.soter.soterserver 2>/dev/null); then
    if printf '%s\n' "$info" | grep -q 'Service Resolver Table:'; then
        echo 'service_resolver_table=PRESENT'
    else echo 'service_resolver_table=UNKNOWN_OR_NO_FILTER'; fi
else echo 'service_resolver_table=UNKNOWN'; fi
if [ -n "${1:-}" ]; then
    if result=$(cmd package query-services --brief --user 0 -a "$1" -p com.tencent.soter.soterserver 2>/dev/null); then
        case "$result" in *com.tencent.soter.soterserver/*) echo 'service_action_resolution=MATCH' ;; *) echo 'service_action_resolution=NO_MATCH_OR_UNAVAILABLE' ;; esac
    else echo 'service_action_resolution=UNKNOWN'; fi
else echo 'service_action_resolution=UNKNOWN_NEEDS_STOCK_ACTION'; fi
DEVICE_READS
}
if ! report=$(read_device); then
    echo 'FAIL: authorized USB transport unavailable'; exit 1
fi
installed_digest=''
# Emit only known keys and values, never unfiltered command output.
while IFS= read -r row; do
    row=${row%$'\r'}
    case "$row" in
        selinux=Enforcing|selinux=Permissive|selinux=Disabled|selinux=UNKNOWN|\
        soterd_process=PRESENT|soterd_process=MISSING_OR_UNAVAILABLE|\
        soterd_init=running|soterd_init=stopped|soterd_init=restarting|soterd_init=stopping|soterd_init=UNKNOWN|\
        soter_hal=PRESENT|soter_hal=MISSING|soter_hal=UNKNOWN|\
        soter_path=/product/app/SoterService/SoterService.apk|soter_path=/system_ext/app/SoterService/SoterService.apk|soter_path=UNKNOWN_REVIEW_LOCALLY|\
        service_resolver_table=PRESENT|service_resolver_table=UNKNOWN_OR_NO_FILTER|service_resolver_table=UNKNOWN|\
        service_action_resolution=MATCH|service_action_resolution=NO_MATCH_OR_UNAVAILABLE|service_action_resolution=UNKNOWN|service_action_resolution=UNKNOWN_NEEDS_STOCK_ACTION)
            printf '%s\n' "$row" ;;
        apk_sha256=*)
            value=${row#*=}
            if [[ "$value" =~ ^[0-9a-fA-F]{64}$ ]]; then installed_digest=$(printf '%s' "$value" | tr 'A-F' 'a-f'); fi ;;
    esac
done <<< "$report"
if [[ -z "$stock_apk" ]]; then
    echo 'signer_sha256=UNKNOWN_NEEDS_VERIFIED_STOCK_APK'
elif [[ ! -f "$stock_apk" ]] || ! command -v "$apksigner_bin" >/dev/null 2>&1; then
    echo 'signer_sha256=UNKNOWN_STOCK_VERIFIER_UNAVAILABLE'
else
    # Official input is verified locally, without copying any device APK.
    if certs=$("$apksigner_bin" verify --print-certs "$stock_apk" 2>/dev/null); then
        cert=$(printf '%s\n' "$certs" | awk '/^Signer #[0-9]+ certificate SHA-256 digest:/ {print $NF}')
        file_digest=$(python3 -c 'import hashlib,sys; h=hashlib.sha256(); f=open(sys.argv[1],"rb");
for b in iter(lambda:f.read(1048576),b""): h.update(b)
print(h.hexdigest())' "$stock_apk" 2>/dev/null) || file_digest=''
        if [[ "$cert" =~ ^[0-9a-fA-F]{64}$ && -n "$installed_digest" && "$file_digest" = "$installed_digest" ]]; then
            printf 'signer_sha256=%s\n' "$cert"
            echo 'stock_apk_byte_match=CONFIRMED'
        else echo 'signer_sha256=UNKNOWN_NO_SINGLE_SIGNER_OR_BYTE_MATCH'; fi
    else echo 'signer_sha256=UNKNOWN_STOCK_SIGNATURE_FAILED'; fi
fi
echo 'payment_result=UNTESTED'
