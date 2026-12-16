#!/usr/bin/env bash
#
# check_apk.sh - показать пакет, версию и ключ подписи APK-файлов.
#
# Использование:
#   ./check_apk.sh file.apk [file2.apk ...]
#   ./check_apk.sh ~/Downloads             # рекурсивно по папке
#
# Ключ печатается как sha1 сертификата в base64. Полезно, чтобы понять, что за
# сборка лежит в файле и совпадает ли она с установленной на телефоне:
#   adb shell dumpsys package <пакет> | grep -E 'versionName|versionCode'
#
#
set -u

KEY_PRELOADS="7XE60X540nq3JXIiFpcVSgM8diY"   # Oculus preloads - то, что нужно Gear VR
KEY_OCULUS_APPS="MxZgtt071YLz39PLrkVGckZooCE" # Oculus Apps - системные компоненты
KEY_OCULUS_VR="Sr9mhPKOEwo6NysnYn803dZ3UiY"   # Oculus VR - на этом телефоне падает

have_py=0
python3 -c "import pyaxmlparser" >/dev/null 2>&1 && have_py=1

apk_info() {
    [ "$have_py" = "1" ] || { printf -- '- -'; return; }
    python3 - "$1" <<'PY' 2>/dev/null || printf -- '- -'
import sys
from pyaxmlparser import APK
a = APK(sys.argv[1])
print(f"{a.package} {a.version_name}")
PY
}

# v1: META-INF/*.RSA inside the archive
der_from_v1() {
    local apk="$1" tmp rsa pem
    tmp="$(mktemp -d)"
    unzip -o -q "$apk" 'META-INF/*' -d "$tmp" 2>/dev/null || { rm -rf "$tmp"; return 1; }
    rsa="$(ls "$tmp"/META-INF/*.RSA 2>/dev/null | head -1)"
    if [ -z "$rsa" ]; then rm -rf "$tmp"; return 1; fi
    pem="$tmp/chain.pem"
    openssl pkcs7 -inform DER -in "$rsa" -print_certs -outform PEM > "$pem" 2>/dev/null || { rm -rf "$tmp"; return 1; }
    awk 'BEGIN{c=0} /BEGIN CERTIFICATE/{c++} {if(c==1) print}' "$pem" > "$tmp/leaf.pem"
    openssl x509 -in "$tmp/leaf.pem" -outform DER > "$2" 2>/dev/null || { rm -rf "$tmp"; return 1; }
    rm -rf "$tmp"
}

# v2/v3: APK Signing Block (no external tools)
der_from_v2() {
    python3 - "$1" "$2" <<'PY'
import struct, sys
path, out = sys.argv[1], sys.argv[2]
data = open(path, 'rb').read()
MAGIC = b'APK Sig Block 42'
i = data.rfind(MAGIC)
if i < 0 or i + 16 != len(data) - 0 and False:
    pass
if i < 0:
    sys.exit(1)
end = i + 16
size = struct.unpack('<Q', data[i-8:i])[0]
start = end - size - 8
if start < 0:
    sys.exit(1)
pos = start + 8
endpairs = end - 8
def rd(buf, p):
    ln = struct.unpack('<I', buf[p:p+4])[0]
    return buf[p+4:p+4+ln], p + 4 + ln
while pos < endpairs:
    plen = struct.unpack('<Q', data[pos:pos+8])[0]
    pid = struct.unpack('<I', data[pos+8:pos+12])[0]
    val = data[pos+12:pos+8+plen]
    if pid in (0x7109871a, 0xf05368c0):   # v2, v3
        signers, _ = rd(val, 0)
        signer, _ = rd(signers, 0)
        signed, _ = rd(signer, 0)
        _, p = rd(signed, 0)        # digests
        certs, p = rd(signed, p)    # certificates
        cert, _ = rd(certs, 0)
        open(out, 'wb').write(cert)
        sys.exit(0)
    pos += 8 + plen
sys.exit(1)
PY
}

cert_info() {
    local apk="$1" tmpf hash cn
    tmpf="$(mktemp)"
    if ! der_from_v1 "$apk" "$tmpf"; then
        if ! der_from_v2 "$apk" "$tmpf" 2>/dev/null; then
            rm -f "$tmpf"
            printf 'no-signature|?'
            return
        fi
    fi
    hash="$(openssl dgst -sha1 -binary < "$tmpf" | base64 | cut -c1-27)"
    cn="$(openssl x509 -inform DER -in "$tmpf" -noout -subject 2>/dev/null |
        sed 's/.*CN *= *//;s/[,/].*//')"
    rm -f "$tmpf"
    printf '%s|%s' "$hash" "${cn:-?}"
}

verdict() {
    local hash="$1" cn="$2"
    case "$hash" in
        "$KEY_PRELOADS")     echo "ДА   Oculus preloads (нужный ключ)" ;;
        "$KEY_OCULUS_APPS")  echo "OK   Oculus Apps" ;;
        "$KEY_OCULUS_VR")    echo "НЕТ  Oculus VR (на Gear VR падает)" ;;
        no-signature)        echo "??   подпись не найдена" ;;
        *)
            case "$cn" in
                *Samsung*) echo "-    Samsung Cert" ;;
                *Facebook*) echo "-    Facebook Inc." ;;
                *) echo "??   неизвестный ключ" ;;
            esac
            ;;
    esac
}

check_one() {
    local apk="$1" info pkg ver cert hash cn
    info="$(apk_info "$apk")"
    pkg="${info%% *}"; ver="${info#* }"
    cert="$(cert_info "$apk")"
    hash="${cert%%|*}"; cn="${cert#*|}"
    printf '%-40s %-36s %-19s %-27s %s\n' \
        "$(basename "$apk")" "$pkg" "$ver" "$hash" "$(verdict "$hash" "$cn")"
}

if [ $# -eq 0 ]; then
    sed -n '3,10p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
fi

printf '%-40s %-36s %-19s %-27s %s\n' 'ФАЙЛ' 'ПАКЕТ' 'ВЕРСИЯ' 'КЛЮЧ (sha1/base64)' 'ИТОГ'
printf '%s\n' "$(printf '%.0s-' {1..40}) $(printf '%.0s-' {1..36}) $(printf '%.0s-' {1..19}) $(printf '%.0s-' {1..27}) -----"

for arg in "$@"; do
    if [ -d "$arg" ]; then
        while IFS= read -r f; do check_one "$f"; done < <(find "$arg" -type f -iname '*.apk' | sort)
    else
        check_one "$arg"
    fi
done

if [ "$have_py" = "0" ]; then
    echo
    echo "Чтобы видеть пакет и версию, поставьте парсер один раз:"
    echo "  pip install --break-system-packages pyaxmlparser"
fi
