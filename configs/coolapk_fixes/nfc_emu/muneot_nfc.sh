#!/system/bin/sh
# MuneotOS original NXP NFC static UID card emulator helper
# Pure POSIX sh (zero awk/python). Safe for /odm read-only EROFS via bind mount.

CONF_TARGET="/odm/etc/libnfc-nxp.conf"
DATA_DIR="${MUNEOT_NFC_DATA_DIR:-/data/adb/muneot_nfc}"
ORIG_CONF="$DATA_DIR/libnfc-nxp.conf.orig"
WORK_CONF="$DATA_DIR/libnfc-nxp.conf"
ACTIVE_UID_FILE="$DATA_DIR/active_uid"
CARDS_FILE="$DATA_DIR/cards.tsv"

mkdir -p "$DATA_DIR"
[ -f "$CARDS_FILE" ] || : > "$CARDS_FILE"

normalize_uid() {
    # Remove colons, hyphens, spaces; convert a-f to A-F
    printf '%s' "$1" | tr -d ': -' | tr 'abcdef' 'ABCDEF'
}

validate_uid() {
    _u="$1"
    _len="${#_u}"
    if [ "$_len" != "8" ] && [ "$_len" != "14" ]; then
        echo "ERR: UID must be 4 bytes (8 hex) or 7 bytes (14 hex), got length $_len" >&2
        return 1
    fi
    case "$_u" in
        *[!0-9A-F]*)
            echo "ERR: UID contains non-hex characters: $_u" >&2
            return 1
            ;;
    esac
    return 0
}

is_mounted() {
    grep -q " $CONF_TARGET " /proc/mounts 2>/dev/null
}

backup_orig() {
    if [ ! -s "$ORIG_CONF" ]; then
        if is_mounted; then
            echo "ERR: $CONF_TARGET is mounted and $ORIG_CONF is missing; run restore first" >&2
            return 1
        fi
        cp -f "$CONF_TARGET" "$ORIG_CONF" || return 1
    fi
    return 0
}

# Pure sh patcher: patches NXP_CORE_CONF length byte (0x33 -> 0x37 for 4B or 0x3A for 7B)
# and TLV tag 33 (33, 00, -> 33, 04, XX, XX, XX, XX, or 33, 07, ...)
patch_conf_file() {
    _src="$1"
    _dst="$2"
    _uid="$3"
    _len="${#_uid}"

    if [ "$_len" = "8" ]; then
        _new_total="37"
        _new_tlen="04"
        _b1=$(printf '%s' "$_uid" | cut -c1-2)
        _b2=$(printf '%s' "$_uid" | cut -c3-4)
        _b3=$(printf '%s' "$_uid" | cut -c5-6)
        _b4=$(printf '%s' "$_uid" | cut -c7-8)
        _replacement="33, 04, $_b1, $_b2, $_b3, $_b4,"
    else
        _new_total="3A"
        _new_tlen="07"
        _b1=$(printf '%s' "$_uid" | cut -c1-2)
        _b2=$(printf '%s' "$_uid" | cut -c3-4)
        _b3=$(printf '%s' "$_uid" | cut -c5-6)
        _b4=$(printf '%s' "$_uid" | cut -c7-8)
        _b5=$(printf '%s' "$_uid" | cut -c9-10)
        _b6=$(printf '%s' "$_uid" | cut -c11-12)
        _b7=$(printf '%s' "$_uid" | cut -c13-14)
        _replacement="33, 07, $_b1, $_b2, $_b3, $_b4, $_b5, $_b6, $_b7,"
    fi

    # Verify expected markers exist before patching
    if ! grep -qE 'NXP_CORE_CONF=\{[[:space:]]*20,[[:space:]]*02,[[:space:]]*33,[[:space:]]*11,' "$_src"; then
        echo "ERR: unexpected NXP_CORE_CONF header in $_src" >&2
        return 1
    fi
    if ! grep -qE '^[[:space:]]*33,[[:space:]]*00,' "$_src"; then
        echo "ERR: missing '33, 00,' LA_NFCID1 entry in $_src" >&2
        return 1
    fi

    # Patch only inside NXP_CORE_CONF={ ... } block
    _in_block=0
    _hdr_done=0
    _tag_done=0
    _tmp="${_dst}.tmp"
    : > "$_tmp"
    while IFS= read -r _line || [ -n "$_line" ]; do
        case "$_line" in
            *NXP_CORE_CONF=\{*)
                _in_block=1
                _line=$(printf '%s' "$_line" | sed "s/20,[[:space:]]*02,[[:space:]]*33,[[:space:]]*11,/20, 02, $_new_total, 11,/")
                _hdr_done=1
                ;;
        esac
        if [ "$_in_block" = "1" ] && [ "$_tag_done" = "0" ]; then
            case "$_line" in
                *"33, 00,"*)
                    _line=$(printf '%s' "$_line" | sed "s/33,[[:space:]]*00,/$_replacement/")
                    _tag_done=1
                    ;;
            esac
        fi
        if [ "$_in_block" = "1" ]; then
            case "$_line" in
                *"}"*) _in_block=0 ;;
            esac
        fi
        printf '%s\n' "$_line" >> "$_tmp"
    done < "$_src"

    if [ "$_hdr_done" != "1" ] || [ "$_tag_done" != "1" ]; then
        rm -f "$_tmp"
        echo "ERR: patch incomplete (hdr=$_hdr_done tag=$_tag_done)" >&2
        return 1
    fi
    mv -f "$_tmp" "$_dst"
    return 0
}

reload_nfc() {
    svc nfc disable >/dev/null 2>&1 || true
    sleep 1
    stop vendor.nfc_hal_service >/dev/null 2>&1 || true
    pkill -f com.android.nfc >/dev/null 2>&1 || true
    sleep 1
    start vendor.nfc_hal_service >/dev/null 2>&1 || true
    sleep 1
    svc nfc enable >/dev/null 2>&1 || true
}

cmd_apply() {
    _raw_uid="$1"
    _no_reload="$2"
    _uid=$(normalize_uid "$_raw_uid")
    validate_uid "$_uid" || return 1
    backup_orig || return 1
    patch_conf_file "$ORIG_CONF" "$WORK_CONF" "$_uid" || return 1
    chown 0:0 "$WORK_CONF" 2>/dev/null || true
    chmod 0644 "$WORK_CONF"
    chcon u:object_r:vendor_configs_file:s0 "$WORK_CONF" 2>/dev/null || true
    if is_mounted; then
        umount "$CONF_TARGET" 2>/dev/null || umount -l "$CONF_TARGET" 2>/dev/null || true
    fi
    mount --bind "$WORK_CONF" "$CONF_TARGET" || {
        echo "ERR: mount --bind failed" >&2
        return 1
    }
    printf '%s\n' "$_uid" > "$ACTIVE_UID_FILE"
    if [ "$_no_reload" != "--no-reload" ]; then
        reload_nfc
    fi
    echo "OK: active UID=$_uid"
}

cmd_restore() {
    _no_reload="$1"
    if is_mounted; then
        umount "$CONF_TARGET" 2>/dev/null || umount -l "$CONF_TARGET" 2>/dev/null || true
    fi
    rm -f "$ACTIVE_UID_FILE"
    if [ "$_no_reload" != "--no-reload" ]; then
        reload_nfc
    fi
    echo "OK: restored random UID"
}

cmd_add() {
    _name="$1"
    _raw_uid="$2"
    _name=$(printf '%s' "$_name" | tr '\t\r\n' '   ')
    [ -n "$_name" ] || { echo "ERR: empty name" >&2; return 1; }
    _uid=$(normalize_uid "$_raw_uid")
    validate_uid "$_uid" || return 1
    # Remove any existing entry with the same UID
    _tmp="$CARDS_FILE.tmp"
    grep -v -F "	$_uid" "$CARDS_FILE" > "$_tmp" 2>/dev/null || : > "$_tmp"
    printf '%s\t%s\n' "$_name" "$_uid" >> "$_tmp"
    mv -f "$_tmp" "$CARDS_FILE"
    echo "OK: saved $_name ($_uid)"
}

cmd_del() {
    _uid=$(normalize_uid "$1")
    validate_uid "$_uid" || return 1
    _tmp="$CARDS_FILE.tmp"
    grep -v -F "	$_uid" "$CARDS_FILE" > "$_tmp" 2>/dev/null || : > "$_tmp"
    mv -f "$_tmp" "$CARDS_FILE"
    echo "OK: deleted $_uid"
}

cmd_status() {
    _cur=""
    [ -f "$ACTIVE_UID_FILE" ] && _cur=$(cat "$ACTIVE_UID_FILE" 2>/dev/null || true)
    _mnt="no"
    is_mounted && _mnt="yes"
    echo "ACTIVE_UID=$_cur"
    echo "MOUNTED=$_mnt"
    echo "CORE_CONF_START"
    grep -A 10 'NXP_CORE_CONF=' "$CONF_TARGET" 2>/dev/null || true
    echo "CORE_CONF_END"
    echo "CARDS_START"
    cat "$CARDS_FILE" 2>/dev/null || true
    echo "CARDS_END"
}

parse_nci_uid() {
    _f=$(printf '%s' "$1" | tr -d ' \t\r\n:' | tr 'abcdef' 'ABCDEF')
    case "$_f" in
        6105*) ;;
        *) return 1 ;;
    esac
    [ "${#_f}" -ge 34 ] || return 1
    _mode=$(printf '%s' "$_f" | cut -c13-14)
    # 00 = NFC-A Passive Poll mode
    [ "$_mode" = "00" ] || return 1
    _ulen=$(printf '%s' "$_f" | cut -c25-26)
    case "$_ulen" in
        04)
            [ "${#_f}" -ge 34 ] || return 1
            _puid=$(printf '%s' "$_f" | cut -c27-34)
            ;;
        07)
            [ "${#_f}" -ge 40 ] || return 1
            _puid=$(printf '%s' "$_f" | cut -c27-40)
            ;;
        *)
            return 1
            ;;
    esac
    validate_uid "$_puid" >/dev/null 2>&1 || return 1
    printf '%s\n' "$_puid"
    return 0
}

cmd_scan() {
    _sec="$1"
    [ -n "$_sec" ] || _sec=12
    case "$_sec" in
        *[!0-9]*) _sec=12 ;;
    esac
    [ "$_sec" -ge 1 ] 2>/dev/null || _sec=12

    _tmp="$DATA_DIR/scan_$$.log"
    : > "$_tmp"
    _baseline=$(logcat -d -t 1 -s NxpNciR:I 2>/dev/null | grep '6105' | tail -n 1 || true)
    _found=""

    logcat -T 1 -s NxpNciR:I > "$_tmp" 2>/dev/null &
    _lpid=$!
    trap 'kill "$_lpid" 2>/dev/null || true; wait "$_lpid" 2>/dev/null || true; rm -f "$_tmp"' INT TERM

    _loops=$((_sec * 4))
    _i=0
    while [ "$_i" -lt "$_loops" ]; do
        if [ -s "$_tmp" ]; then
            while IFS= read -r _line || [ -n "$_line" ]; do
                [ -n "$_baseline" ] && [ "$_line" = "$_baseline" ] && continue
                case "$_line" in
                    *6105*)
                        case "$_line" in
                            *"> "*) _hex="${_line#*> }" ;;
                            *) _hex="$_line" ;;
                        esac
                        _suid=$(parse_nci_uid "$_hex" 2>/dev/null || true)
                        if [ -n "$_suid" ]; then
                            _found="$_suid"
                            break
                        fi
                        ;;
                esac
            done < "$_tmp"
            [ -n "$_found" ] && break
        fi
        sleep 0.25 2>/dev/null || {
            sleep 1
            _i=$((_i + 3))
        }
        _i=$((_i + 1))
    done

    kill "$_lpid" 2>/dev/null || true
    wait "$_lpid" 2>/dev/null || true
    rm -f "$_tmp"
    trap - INT TERM

    if [ -n "$_found" ]; then
        echo "SCANNED_UID=$_found"
        return 0
    fi
    echo "ERR: 扫描超时，请把门禁卡贴在手机背面 NFC 感应区后重试" >&2
    return 1
}

case "$1" in
    apply)
        cmd_apply "$2" "$3"
        ;;
    restore)
        cmd_restore "$2"
        ;;
    add)
        cmd_add "$2" "$3"
        ;;
    del)
        cmd_del "$2"
        ;;
    list)
        cat "$CARDS_FILE" 2>/dev/null || true
        ;;
    status)
        cmd_status
        ;;
    boot)
        if [ -s "$ACTIVE_UID_FILE" ]; then
            _buid=$(cat "$ACTIVE_UID_FILE" 2>/dev/null || true)
            [ -n "$_buid" ] && cmd_apply "$_buid" --no-reload
        fi
        ;;
    scan)
        cmd_scan "$2"
        ;;
    parse-test)
        # Internal unit-test mode: parse-test <hex_frame>
        parse_nci_uid "$2"
        ;;
    patch-test)
        # Internal host unit-test mode: patch-test <src> <dst> <uid>
        _tu=$(normalize_uid "$4")
        validate_uid "$_tu" || exit 1
        patch_conf_file "$2" "$3" "$_tu"
        ;;
    *)
        echo "Usage: $0 {status|apply <UID> [--no-reload]|restore [--no-reload]|add <NAME> <UID>|del <UID>|list|scan [sec]|boot}" >&2
        exit 2
        ;;
esac
