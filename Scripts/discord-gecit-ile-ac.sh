#!/bin/sh
# Discord masaüstünü Geçit motoruna yönlendirilmiş olarak açar (uygulamadaki "Aç" düğmesiyle aynı).
#
# Neden: Sesli görüşmenin çalıştığı doğrulanan düzen, PAC adresinin Discord'a başlatırken
# doğrudan verildiği düzendir. Güncelleyici (updater_bootstrap) PAC okumaz; ona HTTPS_PROXY verilir.
# Sistem ayarlarına, DNS'e ve sertifikalara dokunulmaz. Geçit önce Başlat ile açılmış olmalı.
#
# Kullanım: sh Scripts/discord-gecit-ile-ac.sh [-y]   (-y: açık Discord'u sormadan yeniden başlat)
set -eu

pac_url=$(scutil --proxy | awk '/ProxyAutoConfigURLString/ {print $3}')
case "$pac_url" in
    http://127.0.0.1:473[23][0-9]/gecit.pac) ;;
    *)
        echo "Vexa Geçit etkin görünmüyor (sistem PAC adresi: ${pac_url:-yok}). Önce Vexa Geçit'te Başlat'a basın." >&2
        exit 1
        ;;
esac
port=$(printf '%s' "$pac_url" | sed -E 's#http://127\.0\.0\.1:([0-9]+)/gecit\.pac#\1#')
if [ "$port" -lt 47321 ] || [ "$port" -gt 47330 ]; then
    echo "Beklenmeyen port: $port" >&2
    exit 1
fi
proxy="http://127.0.0.1:$port"

if pgrep -x Discord >/dev/null 2>&1; then
    if [ "${1:-}" != "-y" ]; then
        printf "Discord açık. Kapatılıp Vexa Geçit ile yeniden açılsın mı? [e/H] "
        read -r cevap
        case "$cevap" in e|E|evet|Evet) ;; *) echo "Vazgeçildi."; exit 0 ;; esac
    fi
    osascript -e 'tell application "Discord" to quit' >/dev/null 2>&1 || true
    i=0
    while pgrep -x Discord >/dev/null 2>&1; do
        i=$((i + 1))
        if [ "$i" -gt 40 ]; then
            echo "Discord kapanmadı; Discord'dan tamamen çıkıp (⌘Q) yeniden deneyin." >&2
            exit 1
        fi
        sleep 0.25
    done
fi

open -a Discord \
    --env "HTTPS_PROXY=$proxy" --env "https_proxy=$proxy" \
    --env "HTTP_PROXY=$proxy" --env "http_proxy=$proxy" \
    --env "NO_PROXY=localhost,127.0.0.1,::1" --env "no_proxy=localhost,127.0.0.1,::1" \
    --args "--proxy-pac-url=$pac_url"
echo "Discord Vexa Geçit ile açıldı (port $port)."
