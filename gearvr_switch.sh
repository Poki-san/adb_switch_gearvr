#!/usr/bin/env bash
#
# gearvr_switch.sh - disable / enable Samsung Gear VR services over ADB.
#
# With Gear VR services disabled the phone no longer switches to VR mode when
# docked in the headset, so the headset can be used as a plain dock/holder
# (NOLO, Cardboard, etc.).
#
set -u

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PKG_FILE="$SCRIPT_DIR/gearvr_packages.txt"
STRONG_FILE="$SCRIPT_DIR/gearvr_strong_packages.txt"
QUIRK_FILE="$SCRIPT_DIR/gearvr_quirk_packages.txt"
META_FILE="$SCRIPT_DIR/gearvr_meta_fix.txt"
STATE_FILE="$SCRIPT_DIR/.gearvr_state"
LISTENER_COMPONENT="com.samsung.android.hmt.vrsvc/com.samsung.android.hmt.vrsvc.service.NotificationListener"

ADB_BIN=""
ADB=()
SERIAL=""
PACKAGES=()
STRONG=()
QUIRK=()
META=()
OCULUS=(com.oculus.horizon com.samsung.android.app.vrsetupwizard)
USER_PKGS=""
ALL_PKGS=""
DISABLED_LIST=""

usage() {
    cat <<'EOF'
Usage: gearvr_switch.sh <command>

Commands:
  disable     Disable Gear VR services (no VR mode when docked)
  enable      Re-enable Gear VR services
  status      Show the current state of the Gear VR packages
  wizard      Clear "setup wizard required" after the first dock (see below)
  help        Show this help

Environment:
  ANDROID_SERIAL   Device serial, required when several devices are connected

The package lists are read from gearvr_packages.txt,
gearvr_strong_packages.txt, gearvr_quirk_packages.txt and
gearvr_meta_fix.txt next to this script.

Both disable and enable revert the Meta apps (com.facebook.system,
com.facebook.appmanager) to their factory version -- their updates break the
Oculus app (black screen, "Oculus requires installation"). enable also makes
sure com.oculus.horizon and the Gear VR setup wizard are enabled.

After disable -> enable the very first dock may show the Gear VR setup wizard
once: reinstalling the service wipes the private setting the service uses to
remember that setup was completed. Dock once, remove the phone and run
"wizard" -- the next dock goes straight to VR.
EOF
}

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

find_adb() {
    if [ -x "$SCRIPT_DIR/platform-tools-linux/adb" ]; then
        ADB_BIN="$SCRIPT_DIR/platform-tools-linux/adb"
    elif command -v adb >/dev/null 2>&1; then
        ADB_BIN="$(command -v adb)"
    else
        die "adb not found. Put platform-tools-linux next to this script or install adb."
    fi
}

read_list() {
    local file="$1" out=() raw line
    [ -r "$file" ] || return 0
    while IFS= read -r raw || [ -n "$raw" ]; do
        line="${raw%%#*}"
        line="${line//[[:space:]]/}"
        [ -n "$line" ] || continue
        out+=("$line")
    done < "$file"
    [ "${#out[@]}" -gt 0 ] && printf '%s\n' "${out[@]}"
    return 0
}

load_packages() {
    local list
    PACKAGES=()
    STRONG=()
    QUIRK=()
    META=()
    list="$(read_list "$PKG_FILE")"
    [ -n "$list" ] && mapfile -t PACKAGES <<< "$list"
    list="$(read_list "$STRONG_FILE")"
    [ -n "$list" ] && mapfile -t STRONG <<< "$list"
    list="$(read_list "$QUIRK_FILE")"
    [ -n "$list" ] && mapfile -t QUIRK <<< "$list"
    list="$(read_list "$META_FILE")"
    [ -n "$list" ] && mapfile -t META <<< "$list"
    if [ "${#PACKAGES[@]}" -eq 0 ] && [ "${#STRONG[@]}" -eq 0 ]; then
        die "no packages defined in $PKG_FILE / $STRONG_FILE"
    fi
}

connect() {
    ADB=("$ADB_BIN")
    if [ -n "${ANDROID_SERIAL:-}" ]; then
        ADB+=(-s "$ANDROID_SERIAL")
    fi

    local state
    state="$("${ADB[@]}" get-state 2>/dev/null || true)"
    if [ "$state" != "device" ]; then
        printf 'Error: no usable device (adb get-state: %s).\n' "${state:-unknown}" >&2
        printf 'Connected devices:\n' >&2
        "${ADB[@]}" devices 2>&1 | sed 's/^/  /' >&2
        cat >&2 <<'EOF'

Make sure USB debugging is enabled on the phone and the RSA prompt is accepted.
If several devices are connected, set ANDROID_SERIAL to the target serial.
EOF
        exit 1
    fi

    SERIAL="$("${ADB[@]}" get-serialno 2>/dev/null | tr -d '\r')"
    [ -n "$SERIAL" ] || SERIAL="unknown"
}

fetch_lists() {
    ALL_PKGS="$("${ADB[@]}" exec-out pm list packages -u 2>/dev/null | tr -d '\r')"
    USER_PKGS="$("${ADB[@]}" exec-out pm list packages --user 0 2>/dev/null | tr -d '\r')"
    DISABLED_LIST="$("${ADB[@]}" exec-out pm list packages -d 2>/dev/null | tr -d '\r')"
    if [ -z "$ALL_PKGS" ]; then
        die "failed to read the package list from the device"
    fi
}

is_installed()     { printf '%s\n' "$ALL_PKGS" | grep -qxF "package:$1"; }
is_present_for_user() { printf '%s\n' "$USER_PKGS" | grep -qxF "package:$1"; }
is_disabled()      { printf '%s\n' "$DISABLED_LIST" | grep -qxF "package:$1"; }

is_suspended() {
    "${ADB[@]}" shell dumpsys package "$1" 2>/dev/null |
        tr -d '\r' | grep -q 'User 0:.*suspended=true'
}

is_strong() {
    local p
    for p in "${STRONG[@]+"${STRONG[@]}"}"; do
        [ "$p" = "$1" ] && return 0
    done
    return 1
}

pm_disable() {
    "${ADB[@]}" shell pm disable-user --user 0 "$1" >/dev/null 2>&1 && return 0
    "${ADB[@]}" shell pm disable-user "$1" >/dev/null 2>&1
}

pm_enable() {
    "${ADB[@]}" shell pm enable --user 0 "$1" >/dev/null 2>&1 && return 0
    "${ADB[@]}" shell pm enable "$1" >/dev/null 2>&1
}

get_setting() { "${ADB[@]}" shell settings get "$1" "$2" 2>/dev/null | tr -d '\r'; }

# system_server (GearVrManagerService) force-enables the Gear VR service package
# when the headset is docked, so "pm disable-user" does not survive. The package
# has to be removed for user 0 (the APK stays in /system). A per-user uninstall
# also drops component registrations and settings defaults, so they are captured
# first and restored by "enable".
pm_remove_user() {
    local out
    out="$("${ADB[@]}" shell pm uninstall -k --user 0 "$1" 2>/dev/null | tr -d '\r')"
    case "$out" in *Success*) return 0 ;; esac
    return 1
}

pm_restore_removed() {
    local out
    out="$("${ADB[@]}" shell pm install-existing --user 0 "$1" 2>/dev/null | tr -d '\r')"
    pm_enable "$1" >/dev/null 2>&1 || true
    case "$out" in *talled*) return 0 ;; esac
    return 1
}

# The service keeps its own "vr_platform_mode" in a signature-protected provider
# (content://com.samsung.android.hmt.vrsvc.vr/global), not in Settings.Global, and
# reinstalling the service wipes that provider. On the first dock afterwards
# SetupWizardEvent -> checkSetupWizard resets vr_setupwizard_completed to 0 (the
# provider is still 0 at that moment), so the service shows the setup wizard
# instead of launching VR. The dock itself then primes the provider to 1, so the
# flag written after that dock survives -> this is what "wizard" does.
ensure_wizard_flag() {
    local cur
    cur="$(get_setting global vr_setupwizard_completed)"
    if [ "$cur" = "1" ]; then
        printf '  [ok]   vr_setupwizard_completed is 1\n'
        return 0
    fi
    "${ADB[@]}" shell settings put global vr_setupwizard_completed 1 >/dev/null 2>&1
    printf '  [fix]  vr_setupwizard_completed: %s -> 1 (no setup wizard)\n' "${cur:-unset}"
}

snapshot_state() {
    local pkg="$1" wizard listeners acc perm
    [ -f "$STATE_FILE" ] && return 0

    wizard="$(get_setting global vr_setupwizard_completed)"
    listeners="$(get_setting secure enabled_notification_listeners)"
    acc="$(get_setting secure enabled_accessibility_services)"

    {
        printf 'wizard=%s\n' "${wizard:-null}"
        if printf '%s' "$listeners" | grep -q 'com.samsung.android.hmt.vrsvc/'; then
            printf 'listener=1\n'
        else
            printf 'listener=0\n'
        fi
        if printf '%s' "$acc" | grep -q 'com.samsung.android.hmt.vrsvc/'; then
            printf 'accessibility=%s\n' "$acc"
        fi
        "${ADB[@]}" shell dumpsys package "$pkg" 2>/dev/null | tr -d '\r' |
            sed -n '/runtime permissions:/,/^$/p' | grep 'granted=true,' |
            sed 's/^[[:space:]]*//; s/:.*//' | sort -u |
            while IFS= read -r perm; do
                [ -n "$perm" ] && printf 'perm=%s\n' "$perm"
            done
    } > "$STATE_FILE"
}

restore_state() {
    local pkg="$1" line key val listener_report
    local restore_listener=0 acc="" wizard_set=0 wizard="" perms=() lines=()
    [ -f "$STATE_FILE" ] || return 0

    # Read the snapshot first: adb inside a while-read loop would swallow stdin.
    while IFS= read -r line; do lines+=("$line"); done < "$STATE_FILE"

    for line in "${lines[@]+"${lines[@]}"}"; do
        key="${line%%=*}"
        val="${line#*=}"
        case "$key" in
            wizard) wizard="$val"; wizard_set=1 ;;
            listener) restore_listener="$val" ;;
            accessibility) acc="$val" ;;
            perm) [ -n "$val" ] && perms+=("$val") ;;
        esac
    done

    local p
    for p in "${perms[@]+"${perms[@]}"}"; do
        "${ADB[@]}" shell pm grant --user 0 "$pkg" "$p" >/dev/null 2>&1
    done
    if [ -n "$acc" ]; then
        "${ADB[@]}" shell settings put secure enabled_accessibility_services "$acc" >/dev/null 2>&1
    fi

    if [ "$restore_listener" = "1" ]; then
        # install-existing leaves the package in the "stopped" state; the
        # notification manager cannot bind a listener of a stopped app and drops
        # the entry again. Starting the app once clears that state. Done before
        # the setup flag is written: starting the service app can reset it.
        "${ADB[@]}" shell am start -n com.samsung.android.hmt.vrsvc/.MainActivity >/dev/null 2>&1
        sleep 3
        "${ADB[@]}" shell input keyevent KEYCODE_HOME >/dev/null 2>&1
        for _ in 1 2 3 4 5; do
            listener_report="$(get_setting secure enabled_notification_listeners)"
            if printf '%s' "$listener_report" | grep -q 'com.samsung.android.hmt.vrsvc/'; then
                printf '  [ok]   notification listener is granted again\n'
                break
            fi
            "${ADB[@]}" shell cmd notification allow_listener "$LISTENER_COMPONENT" >/dev/null 2>&1
            sleep 1
        done
        listener_report="$(get_setting secure enabled_notification_listeners)"
        if ! printf '%s' "$listener_report" | grep -q 'com.samsung.android.hmt.vrsvc/'; then
            printf '  [warn] notification listener could not be restored automatically\n'
            printf '         run: adb shell cmd notification allow_listener %s\n' "$LISTENER_COMPONENT"
        fi
    fi

    if [ "$wizard_set" = "1" ]; then
        if [ "$wizard" = "null" ] || [ -z "$wizard" ]; then
            "${ADB[@]}" shell settings delete global vr_setupwizard_completed >/dev/null 2>&1
        else
            "${ADB[@]}" shell settings put global vr_setupwizard_completed "$wizard" >/dev/null 2>&1
        fi
    fi
    rm -f "$STATE_FILE"
}

# Gear VR SetupChecker wants these packages installed, but their builds crash on
# start (see gearvr_quirk_packages.txt), and a crash loop leaves the headset on a
# black screen. Keeping them installed but disabled avoids the launch entirely.
ensure_quirk_disabled() {
    local pkg
    for pkg in "${QUIRK[@]+"${QUIRK[@]}"}"; do
        if ! is_installed "$pkg"; then
            printf '  [skip] %s (not installed)\n' "$pkg"
            continue
        fi
        if is_disabled "$pkg"; then
            printf '  [ok]   %s (installed, disabled)\n' "$pkg"
            continue
        fi
        if pm_disable "$pkg"; then
            printf '  [off]  %s (installed, disabled; it crashes when launched)\n' "$pkg"
        else
            printf '  [warn] %s could not be disabled\n' "$pkg"
        fi
    done
}

# Play Store updates of the Meta installer/manager reject the Oculus signing key
# (see gearvr_meta_fix.txt), which makes the Oculus app crash. Removing the update
# reverts them to the factory version that works.
ensure_oculus_enabled() {
    local pkg
    for pkg in "${OCULUS[@]}"; do
        if ! is_installed "$pkg"; then
            printf '  [skip] %s (not installed)\n' "$pkg"; continue
        fi
        if ! is_present_for_user "$pkg"; then
            if pm_restore_removed "$pkg"; then
                printf '  [on]   %s (restored for user 0)\n' "$pkg"
            else
                printf '  [warn] %s: could not restore\n' "$pkg"
            fi
            continue
        fi
        if is_disabled "$pkg"; then
            if pm_enable "$pkg" >/dev/null 2>&1; then
                printf '  [on]   %s (enabled again)\n' "$pkg"
            else
                printf '  [warn] %s: could not enable\n' "$pkg"
            fi
        else
            printf '  [ok]   %s is enabled\n' "$pkg"
        fi
    done
}

ensure_meta_factory() {
    local pkg before after path
    for pkg in "${META[@]+"${META[@]}"}"; do
        if ! is_installed "$pkg"; then
            printf '  [skip] %s (not installed)\n' "$pkg"
            continue
        fi
        before="$("${ADB[@]}" shell dumpsys package "$pkg" 2>/dev/null |
            tr -d '\r' | grep -m1 versionName | sed 's/.*versionName=//')"
        path="$("${ADB[@]}" shell pm path "$pkg" 2>/dev/null | tr -d '\r' | head -1)"
        case "$path" in
            *"/system/"*|*"/product/"*|*"/vendor/"*|*"/odm/"*)
                printf '  [ok]   %s at factory version (%s)\n' "$pkg" "${before:-unknown}"
                continue
                ;;
        esac
        if "${ADB[@]}" shell pm uninstall "$pkg" >/dev/null 2>&1; then
            after="$("${ADB[@]}" shell dumpsys package "$pkg" 2>/dev/null |
                tr -d '\r' | grep -m1 versionName | sed 's/.*versionName=//')"
            if [ "$before" != "$after" ]; then
                printf '  [fix]  %s: %s -> %s (factory version)\n' "$pkg" "$before" "$after"
            else
                printf '  [ok]   %s already at factory version (%s)\n' "$pkg" "${after:-unknown}"
            fi
        else
            printf '  [warn] %s: could not remove the update (%s)\n' "$pkg" "${before:-unknown}"
        fi
    done
}

package_state() {
    local pkg="$1"
    if ! is_installed "$pkg"; then
        echo 'not installed'
    elif is_strong "$pkg"; then
        if ! is_present_for_user "$pkg"; then
            echo 'REMOVED (off)'
        elif is_suspended "$pkg"; then
            echo 'SUSPENDED'
        elif is_disabled "$pkg"; then
            echo 'DISABLED'
        else
            echo 'enabled'
        fi
    elif is_disabled "$pkg"; then
        echo 'DISABLED'
    else
        echo 'enabled'
    fi
}

is_off() {
    case "$(package_state "$1")" in
        DISABLED|SUSPENDED|'REMOVED (off)') return 0 ;;
    esac
    return 1
}

meta_line() {
    local pkg="$1" ver path state
    if ! is_installed "$pkg"; then
        printf '  %-45s %s\n' "$pkg" 'not installed'
        return 0
    fi
    ver="$("${ADB[@]}" shell dumpsys package "$pkg" 2>/dev/null |
        tr -d '\r' | grep -m1 versionName | sed 's/.*versionName=//')"
    path="$("${ADB[@]}" shell pm path "$pkg" 2>/dev/null | tr -d '\r' | head -1)"
    case "$path" in
        *"/system/"*|*"/product/"*|*"/vendor/"*|*"/odm/"*) state='factory' ;;
        *) state='UPDATED (breaks Oculus!)' ;;
    esac
    printf '  %-45s %s  [%s]\n' "$pkg" "${ver:-unknown}" "$state"
}

print_status() {
    fetch_lists

    printf 'Device: %s\n\n' "$SERIAL"
    printf '  %-45s %s\n' 'PACKAGE' 'STATE'
    printf '  %-45s %s\n' '---------------------------------------------' '---------------'

    local pkg state installed_count=0 off_count=0
    for pkg in "${PACKAGES[@]+"${PACKAGES[@]}"}" "${STRONG[@]+"${STRONG[@]}"}"; do
        state="$(package_state "$pkg")"
        if [ "$state" != 'not installed' ]; then
            installed_count=$((installed_count + 1))
            is_off "$pkg" && off_count=$((off_count + 1))
        fi
        printf '  %-45s %s\n' "$pkg" "$state"
    done

    if [ "${#META[@]}" -gt 0 ]; then
        printf '\n  %-45s %s\n' 'META APPS' 'VERSION'
        printf '  %-45s %s\n' '---------------------------------------------' '---------------'
        local m
        for m in "${META[@]}"; do
            meta_line "$m"
        done
    fi

    printf '\n  %-45s %s\n' 'OCULUS' 'STATE'
    printf '  %-45s %s\n' '---------------------------------------------' '---------------'
    local o
    for o in "${OCULUS[@]}"; do
        if ! is_installed "$o"; then
            printf '  %-45s %s\n' "$o" 'not installed'
        else
            printf '  %-45s %s\n' "$o" "$(package_state "$o")"
        fi
    done

    printf '\n  %-45s %s\n' 'VR SETTINGS' 'VALUE'
    printf '  %-45s %s\n' '---------------------------------------------' '---------------'
    local sval
    sval="$(get_setting global vr_setupwizard_completed)"
    printf '  %-45s %s\n' 'vr_setupwizard_completed' "${sval:-unset}"

    printf '\n  Installed: %d, off: %d\n' "$installed_count" "$off_count"
    if [ "$off_count" -eq 0 ]; then
        printf '  Gear VR services are ON.\n'
    elif [ "$off_count" -eq "$installed_count" ]; then
        printf '  Gear VR services are OFF.\n'
    else
        printf '  Gear VR services are PARTIALLY disabled.\n'
    fi
}

do_disable() {
    fetch_lists

    printf 'Disabling Gear VR services on %s ...\n\n' "$SERIAL"
    local pkg rc=0
    for pkg in "${PACKAGES[@]+"${PACKAGES[@]}"}"; do
        if ! is_installed "$pkg"; then
            printf '  [skip] %s (not installed)\n' "$pkg"; continue
        fi
        if is_disabled "$pkg"; then
            printf '  [ok]   %s (already disabled)\n' "$pkg"; continue
        fi
        if pm_disable "$pkg"; then
            printf '  [off]  %s\n' "$pkg"
        else
            printf '  [fail] %s\n' "$pkg"; rc=1
        fi
    done

    for pkg in "${STRONG[@]+"${STRONG[@]}"}"; do
        if ! is_installed "$pkg"; then
            printf '  [skip] %s (not installed)\n' "$pkg"; continue
        fi
        if ! is_present_for_user "$pkg"; then
            printf '  [ok]   %s (already off)\n' "$pkg"; continue
        fi
        snapshot_state "$pkg"
        if [ -f "$STATE_FILE" ]; then
            printf '  [save] permissions and settings saved to %s\n' "${STATE_FILE##*/}"
        else
            printf '  [warn] could not save the current state\n'
        fi
        if is_suspended "$pkg"; then
            "${ADB[@]}" shell pm unsuspend --user 0 "$pkg" >/dev/null 2>&1
        fi
        if pm_remove_user "$pkg"; then
            printf '  [off]  %s (removed for user 0, data kept)\n' "$pkg"
        else
            printf '  [fail] %s\n' "$pkg"; rc=1
        fi
    done

    ensure_quirk_disabled
    ensure_meta_factory

    "${ADB[@]}" shell input keyevent KEYCODE_HOME >/dev/null 2>&1 || true

    printf '\n'
    print_status
    return "$rc"
}

do_wizard() {
    fetch_lists
    printf 'Clearing the Gear VR setup wizard flag on %s ...\n\n' "$SERIAL"
    ensure_meta_factory
    ensure_oculus_enabled
    ensure_wizard_flag
    printf '\n'
    print_status
}

do_enable() {
    fetch_lists

    printf 'Enabling Gear VR services on %s ...\n\n' "$SERIAL"
    local pkg rc=0
    for pkg in "${STRONG[@]+"${STRONG[@]}"}"; do
        if ! is_installed "$pkg"; then
            printf '  [skip] %s (not installed)\n' "$pkg"; continue
        fi
        if ! is_present_for_user "$pkg"; then
            if pm_restore_removed "$pkg"; then
                printf '  [on]   %s (restored for user 0)\n' "$pkg"
            else
                printf '  [fail] %s\n' "$pkg"; rc=1; continue
            fi
        elif is_suspended "$pkg"; then
            if "${ADB[@]}" shell pm unsuspend --user 0 "$pkg" >/dev/null 2>&1; then
                printf '  [on]   %s (unsuspended)\n' "$pkg"
            fi
        fi
        is_disabled "$pkg" && pm_enable "$pkg" >/dev/null 2>&1
        if [ ! -f "$STATE_FILE" ] && ! is_suspended "$pkg"; then
            printf '  [ok]   %s (already enabled)\n' "$pkg"
        fi
    done

    for pkg in "${PACKAGES[@]+"${PACKAGES[@]}"}"; do
        if ! is_installed "$pkg"; then
            printf '  [skip] %s (not installed)\n' "$pkg"; continue
        fi
        if ! is_disabled "$pkg"; then
            printf '  [ok]   %s (already enabled)\n' "$pkg"; continue
        fi
        if pm_enable "$pkg"; then
            printf '  [on]   %s\n' "$pkg"
        else
            printf '  [fail] %s\n' "$pkg"; rc=1
        fi
    done

    ensure_quirk_disabled
    ensure_meta_factory
    ensure_oculus_enabled

    if [ -f "$STATE_FILE" ]; then
        # Before the service app is started by restore_state: a 0 platform mode
        # makes it wipe the setup flag again.
        printf '\n'
        restore_state "${STRONG[0]}"
        [ -f "$STATE_FILE" ] || printf '  [ok]   permissions and settings restored\n'
    else
        printf '\n'
    fi
    ensure_wizard_flag

    printf '\n'
    print_status
    printf '\n  После первой стыковки может один раз появиться мастер настройки:\n'
    printf '  переустановка службы стирает её внутреннюю настройку. Выньте телефон\n'
    printf '  и выполните: %s wizard\n' "$(basename "$0")"
    return "$rc"
}

main() {
    case "${1:-}" in
        disable|off) find_adb; load_packages; connect; do_disable ;;
        enable|on)   find_adb; load_packages; connect; do_enable ;;
        status)      find_adb; load_packages; connect; print_status ;;
        wizard|fix)  find_adb; load_packages; connect; do_wizard ;;
        help|-h|--help|"") usage ;;
        *) printf 'Unknown command: %s\n\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
}

main "$@"
