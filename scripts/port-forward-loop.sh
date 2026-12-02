#!/usr/bin/env bash
# Mantem um port-forward ativo (reconecta quando o pod reinicia).
# Uso: port-forward-loop.sh <servico> <porta-local> <porta-servico>
set -u
svc="$1"; local_port="$2"; remote_port="$3"
ctx="${NETMON_CONTEXT:-minikube}"

while true; do
  kubectl --context "$ctx" -n netmon port-forward --address 127.0.0.1 \
    "svc/$svc" "$local_port:$remote_port"
  sleep 3
done
