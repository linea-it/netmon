# netmon em Docker Compose (host remoto simples)

Variante do [netmon do minikube](../README.md) para um host remoto pequeno (ex.: instancia de 512 MiB da Amazon Lightsail), **sem Kubernetes e sem toast do Windows**. São os mesmos componentes e a **mesma configuração** (`../config/`), só o empacotamento muda.

## Cabe num host de 411 MiB?

Com os limites abaixo, os 5 serviços somam **416 MiB** e o Grafana (opcional) mais 192 MiB. Não cabe nos 185 MiB livres atuais. Duas medidas resolvem:

1. **Adicionar swap** (o host não tem nenhum):

   ```bash
   sudo fallocate -l 2G /swapfile
   sudo chmod 600 /swapfile
   sudo mkswap /swapfile
   sudo swapon /swapfile
   echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
   ```

2. **Sem Grafana**, o que é o caso dos hosts bem pequenos. Ele é o maior consumidor e só serve para gráficos; o histórico continua no VictoriaMetrics e os alertas continuam funcionando via ntfy. Suba sem ele (padrão) ou ligue depois com `--profile gui`.

Com swap de 2 Gi, sobe folgado. Disco é suficiente (17 Gi livres; o volume de métricas fica em poucos MB).

## Pré-requisitos no host

- Docker Engine instalado e rodando (`docker --version`);
- a raiz deste repositório;
- saída para a internet (imagens do Docker Hub) e **ICMP de saída** até os hosts monitorados;
- portas `3000` e `8080` **fechadas no firewall** e no grupo de segurança: são publicadas só em `127.0.0.1`.

## Subir

A partir da raiz do repositório:

```bash
cd docker
docker compose up -d
```

Estado: `docker compose ps`. Logs de um serviço: `docker compose logs -f victoriametrics`.

Acesso (no próprio host ou pelo túnel abaixo): Grafana em <http://127.0.0.1:3000> (sem login) e alertas em <http://127.0.0.1:8080/netmon-alerts>.

### Túnel SSH a partir do seu PC

```bash
ssh -L 3000:localhost:3000 -L 8080:localhost:8080 ec2-user@<ip-publico>
```

> Só publique as portas em `127.0.0.1`, como está no compose. O Grafana aqui entra sem login (acesso anônimo de administrador) e o ntfy não exige autenticação; publicar na interface pública expõe os dois a qualquer um.

## Alertas no Windows (opcional)

Fora do host, os alertas são vistos no ntfy. Para receber os toasts do Windows, rode o assinante local apontando para o ntfy remoto:

```bash
NETMON_NTFY_URL=http://127.0.0.1:8080 bash scripts/toast-subscriber.sh
```

(e no Windows, via o túnel SSH acima.) Sem isso, o ntfy guarda o histórico no tópico e o acesso pelo navegador substitui o toast.

## Configuração

A mesma de `../config/` (hosts em `targets.yaml`, alertas em `alerts.yaml`). Depois de editar, reaplique com `docker compose up -d` de novo: os volumes montam o arquivo, então a mudança entra na próxima subida (reiniciar só o serviço afetado basta, ex.: `docker compose up -d ping-exporter`).

## Atualizar e parar

```bash
docker compose pull && docker compose up -d   # novas imagens
docker compose down                             # para tudo (os dados ficam nos volumes)
```

Os dados (métricas 180 dias, estado do Alertmanager, cache do ntfy) ficam nos volumes `netmon-data`, `alertmanager-data`, `ntfy-cache` e `grafana-data`. Parar ou atualizar não apaga nada.

## Diferenças para a versão minikube

| | minikube | Docker Compose |
| --- | --- | --- |
| Orquestração | Kubernetes (minikube + Docker) | Compose |
| Memória | ~2 GiB no nó inteiro | ~416 MiB sem Grafana |
| Notificação | toast do Windows | ntfy via navegador (ou toast via assinante local) |
| Configuração | `../config` | a mesma |
