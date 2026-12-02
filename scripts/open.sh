#!/usr/bin/env bash
# Abre o acesso local: port-forward do Grafana e do ntfy + assinante de toast.
# Uso: bash open.sh [start|stop|status]     (padrao: start)
# Rodar dentro do WSL. As portas ficam acessiveis tambem no Windows (localhost).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPTS="$ROOT/scripts"
STATE="$ROOT/.state"
CTX="${NETMON_CONTEXT:-minikube}"
GRAFANA_PORT="${NETMON_GRAFANA_PORT:-3000}"
NTFY_PORT=8080
export NETMON_CONTEXT="$CTX"
mkdir -p "$STATE"

running() { [[ -f "$STATE/$1.pid" ]] && kill -0 "$(cat "$STATE/$1.pid")" 2>/dev/null; }

start_bg() {
  local name="$1"; shift
  if running "$name"; then
    echo "$name: ja em execucao (pid $(cat "$STATE/$name.pid"))"
    return
  fi
  # setsid: novo grupo de processos, para o "stop" encerrar o loop e o filho juntos.
  setsid nohup "$@" >"$STATE/$name.log" 2>&1 </dev/null &
  echo $! >"$STATE/$name.pid"
  echo "$name: iniciado (pid $!)"
}

stop_all() {
  local f name pid
  for f in "$STATE"/*.pid; do
    [[ -e "$f" ]] || continue
    name="$(basename "$f" .pid)"
    pid="$(cat "$f")"
    kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
    rm -f "$f"
    echo "$name: parado"
  done
}

show_status() {
  local n
  for n in pf-grafana pf-ntfy toast; do
    if running "$n"; then echo "$n: em execucao (pid $(cat "$STATE/$n.pid"))"; else echo "$n: parado"; fi
  done
}

case "${1:-start}" in
  start)
    kubectl --context "$CTX" -n netmon get deploy/grafana >/dev/null 2>&1 \
      || { echo "ERRO: monitor nao instalado/minikube parado. Rode: bash $SCRIPTS/install.sh" >&2; exit 1; }
    start_bg pf-grafana bash "$SCRIPTS/port-forward-loop.sh" grafana "$GRAFANA_PORT" 3000
    start_bg pf-ntfy    bash "$SCRIPTS/port-forward-loop.sh" ntfy "$NTFY_PORT" 80
    start_bg toast      bash "$SCRIPTS/toast-subscriber.sh"
    echo
    echo "Grafana: http://localhost:$GRAFANA_PORT   (sem login)"
    echo "Alertas: toast do Windows via ntfy (topico netmon-alerts, http://localhost:$NTFY_PORT/netmon-alerts)"
    echo "Logs em $STATE/. Parar tudo: bash $SCRIPTS/open.sh stop"
    ;;
  stop) stop_all ;;
  status) show_status ;;
  *) echo "uso: $0 [start|stop|status]" >&2; exit 2 ;;
esac
