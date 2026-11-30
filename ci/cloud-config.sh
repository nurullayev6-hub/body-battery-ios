#!/usr/bin/env bash
# Общие настройки «Резерв Облако» для деплоя сервера и сборки TestFlight.
#   source ci/cloud-config.sh            — выставляет REZERV_INVITE_EFFECTIVE и REZERV_CLOUD_URL_EFFECTIVE
#   ci/cloud-config.sh write             — ещё и пишет Rezerv/Resources/CloudConfig.json (только для TestFlight!)
# Код приглашения: секрет REZERV_INVITE, а если его нет — выводится из CLOUDFLARE_ACCOUNT_ID,
# поэтому сервер и сборка получают один и тот же код без лишних шагов.
# Адрес: секрет REZERV_CLOUD_URL, а если его нет — спрашиваем у Cloudflare адрес workers.dev аккаунта.

REZERV_INVITE_EFFECTIVE="${REZERV_INVITE:-}"
if [ -z "$REZERV_INVITE_EFFECTIVE" ] && [ -n "${CLOUDFLARE_ACCOUNT_ID:-}" ]; then
  REZERV_INVITE_EFFECTIVE=$(printf 'rezerv-invite:%s' "$CLOUDFLARE_ACCOUNT_ID" | openssl dgst -sha256 -r | cut -c1-24)
fi

REZERV_CLOUD_URL_EFFECTIVE="${REZERV_CLOUD_URL:-}"
if [ -z "$REZERV_CLOUD_URL_EFFECTIVE" ] && [ -n "${CLOUDFLARE_API_TOKEN:-}" ] && [ -n "${CLOUDFLARE_ACCOUNT_ID:-}" ]; then
  sub=$(curl -sf -H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" \
    "https://api.cloudflare.com/client/v4/accounts/$CLOUDFLARE_ACCOUNT_ID/workers/subdomain" \
    | python3 -c 'import sys,json; print((json.load(sys.stdin).get("result") or {}).get("subdomain") or "")' 2>/dev/null || true)
  [ -n "$sub" ] && REZERV_CLOUD_URL_EFFECTIVE="https://rezerv-cloud.$sub.workers.dev"
fi
export REZERV_INVITE_EFFECTIVE REZERV_CLOUD_URL_EFFECTIVE

if [ "${1:-}" = "write" ]; then
  if [ -n "$REZERV_CLOUD_URL_EFFECTIVE" ] && [ -n "$REZERV_INVITE_EFFECTIVE" ]; then
    python3 -c 'import json,sys; json.dump({"url": sys.argv[1], "invite": sys.argv[2]}, open("Rezerv/Resources/CloudConfig.json", "w"))' \
      "$REZERV_CLOUD_URL_EFFECTIVE" "$REZERV_INVITE_EFFECTIVE"
    echo "Резерв Облако встроено в сборку: $REZERV_CLOUD_URL_EFFECTIVE"
  else
    echo "Резерв Облако не настроено (нет секретов Cloudflare) — адрес и код вводятся в приложении вручную."
  fi
fi
