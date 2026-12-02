#!/usr/bin/env bash
# Dispara um alerta de teste ponta a ponta: Alertmanager -> ntfy -> toast.
# Antes: bash open.sh start. Depois de ~25 s o alerta e resolvido (segundo toast).
set -euo pipefail

CTX="${NETMON_CONTEXT:-minikube}"
am() { kubectl --context "$CTX" -n netmon exec deploy/alertmanager -- amtool "$@" --alertmanager.url=http://localhost:9093; }

echo "Disparando alerta de teste..."
am alert add alertname=NetmonTest instance=teste severity=info \
  --annotation='summary="Alerta de teste do netmon"' \
  --annotation='description="Se voce viu isto como toast, o caminho Alertmanager -> ntfy -> Windows esta ok."'

echo "Aguardando o envio (group_wait = 10s)..."
sleep 25

echo "Resolvendo o alerta de teste..."
am alert add alertname=NetmonTest instance=teste severity=info \
  --annotation='summary="Alerta de teste do netmon"' \
  --end="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "Pronto. O toast de 'Resolved' chega em ate ~1 min (group_interval)."
