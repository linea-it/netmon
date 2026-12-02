#!/usr/bin/env bash
# Assina o topico do ntfy e mostra cada alerta como toast do Windows
# (via powershell.exe, scripts/toast.ps1). Reconecta sozinho.
# Uso: toast-subscriber.sh   (normalmente iniciado por open.sh)
set -u

SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE_URL="${NETMON_NTFY_URL:-http://127.0.0.1:8080}"
TOPIC="${NETMON_NTFY_TOPIC:-netmon-alerts}"

toast_ps1=""
if command -v powershell.exe >/dev/null 2>&1 && command -v wslpath >/dev/null 2>&1; then
  toast_ps1="$(wslpath -w "$SCRIPTS/toast.ps1")"
else
  echo "AVISO: powershell.exe indisponivel; alertas so serao registrados no log." >&2
fi

notify() {
  local title="$1" message="$2"
  printf '[%s] %s | %s\n' "$(date '+%F %T')" "$title" "${message//$'\n'/ / }"
  [[ -n "$toast_ps1" ]] || return 0
  powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$toast_ps1" \
    -TitleB64 "$(printf '%s' "$title" | base64 -w0)" \
    -MessageB64 "$(printf '%s' "$message" | base64 -w0)" >/dev/null 2>&1 || true
}

since="$(date +%s)"
while true; do
  # --fail: se o port-forward ainda nao subiu, o curl sai e tentamos de novo.
  while IFS= read -r line; do
    [[ "$(jq -r '.event // empty' <<<"$line" 2>/dev/null)" == "message" ]] || continue
    since="$(jq -r '.id' <<<"$line")"
    notify "$(jq -r '.title // .topic' <<<"$line")" "$(jq -r '.message // ""' <<<"$line")"
  done < <(curl -sN --fail "$BASE_URL/$TOPIC/json?since=$since" 2>/dev/null)
  sleep 3
done
