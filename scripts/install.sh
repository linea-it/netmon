#!/usr/bin/env bash
# Instala (ou reinstala) o monitor de rede no minikube. Idempotente.
# Rodar dentro do WSL:  bash scripts/install.sh
#
# Variaveis opcionais:
#   NETMON_CONTEXT      contexto/perfil do minikube (padrao: minikube)
#   NETMON_ICMP_TARGET  destino do teste de ICMP (padrao: 1.1.1.1)
# Opcao: --skip-icmp-check  pula o teste de ICMP de dentro do cluster
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CTX="${NETMON_CONTEXT:-minikube}"
NS=netmon
ICMP_TARGET="${NETMON_ICMP_TARGET:-1.1.1.1}"
SKIP_ICMP=0
[[ "${1:-}" == "--skip-icmp-check" ]] && SKIP_ICMP=1

k() { kubectl --context "$CTX" "$@"; }
log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERRO: %s\n' "$*" >&2; exit 1; }

for cmd in minikube kubectl jq; do
  command -v "$cmd" >/dev/null || die "'$cmd' nao encontrado no PATH (rode este script dentro do WSL)."
done

# 1. minikube no ar -----------------------------------------------------------
log "Verificando o minikube (perfil '$CTX')"
if ! minikube status -p "$CTX" --format '{{.Host}}/{{.APIServer}}' 2>/dev/null | grep -qx 'Running/Running'; then
  echo "minikube parado; iniciando..."
  minikube start -p "$CTX"
fi

mem_ki="$(k get nodes -o jsonpath='{.items[0].status.allocatable.memory}' | tr -dc '0-9')"
if [[ -n "$mem_ki" && "$mem_ki" -lt 2000000 ]]; then
  echo "AVISO: o no do minikube tem so $((mem_ki / 1024)) MiB alocaveis; o monitor pede ~1 GiB." >&2
  echo "       Considere: minikube stop && minikube start --memory=4096" >&2
fi

# 2. ICMP funciona de dentro do cluster? ---------------------------------------
if [[ "$SKIP_ICMP" -eq 0 ]]; then
  log "Testando ICMP de dentro do cluster (ping $ICMP_TARGET)"
  k -n default delete pod netmon-icmp-test --ignore-not-found >/dev/null
  if ! k -n default run netmon-icmp-test --rm -i --restart=Never --image=busybox:1.36 \
        --command -- ping -c 3 -W 3 "$ICMP_TARGET"; then
    die "o cluster nao consegue enviar ICMP para $ICMP_TARGET. Verifique a rede do WSL/Docker,
       use NETMON_ICMP_TARGET=<host que responde ping> ou --skip-icmp-check."
  fi
fi

# 3. Aplica os manifestos ------------------------------------------------------
log "Aplicando manifestos (kubectl apply -k)"
k apply -k "$ROOT"

log "Aguardando os pods"
for d in victoriametrics ping-exporter vmalert alertmanager ntfy grafana; do
  k -n "$NS" rollout status "deploy/$d" --timeout=300s
done

# 4. Confere se as metricas de ping chegaram ao VictoriaMetrics ------------------
vm_query() {
  local enc
  enc="$(jq -rn --arg q "$1" '$q|@uri')"
  k get --raw "/api/v1/namespaces/$NS/services/http:victoriametrics:8428/proxy/api/v1/query?query=$enc" \
    | jq -r '.data.result[0].value[1] // "0"'
}

log "Aguardando as primeiras metricas de ping"
total=0
for _ in $(seq 1 30); do
  total="$(vm_query 'count(ping_rtt_mean_seconds)' 2>/dev/null || echo 0)"
  [[ "$total" != "0" ]] && break
  sleep 5
done
[[ "$total" != "0" ]] || die "nenhuma metrica de ping em 150s. Veja: kubectl --context $CTX -n $NS logs deploy/ping-exporter"

alive="$(vm_query 'count(ping_loss_ratio < 1)' 2>/dev/null || echo 0)"
echo "Alvos monitorados: $total | respondendo ao ping: $alive"
if [[ "$alive" == "0" ]]; then
  echo "AVISO: nenhum alvo respondeu ainda. Se os hosts de config/targets.yaml deveriam responder," >&2
  echo "       confira ICMP/firewall; alertas de HostUnreachable vao disparar em ~2 min." >&2
fi

cat <<EOF

Pronto. Proximos passos:
  bash $ROOT/scripts/open.sh start       # Grafana em http://localhost:3000 + alertas como toast no Windows
  bash $ROOT/scripts/test-alert.sh       # dispara um alerta de teste ponta a ponta
EOF
