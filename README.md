# netmon: monitor leve de rede no minikube

Monitora por ICMP (ping) a **perda de pacotes** e a **latência** de hosts remotos e avisa localmente, com toast do Windows, quando algo piora ou volta ao normal. É uma alternativa leve ao Zabbix: sem PostgreSQL/MySQL, sem agentes, e toda a configuração fica versionada neste diretório. Se o minikube for reinstalado, o monitor volta com um comando.

Sumário

1. [Como funciona](#1-como-funciona)
2. [Requisitos](#2-requisitos)
3. [Instalação passo a passo](#3-instalação-passo-a-passo)
4. [Configuração e edição](#4-configuração-e-edição)
5. [Operação do dia a dia](#5-operação-do-dia-a-dia)
6. [Atualizar, reinstalar e desinstalar](#6-atualizar-reinstalar-e-desinstalar)
7. [Problemas comuns](#7-problemas-comuns)
8. [Estrutura do diretório](#8-estrutura-do-diretório)
9. [Screenshots](#screenshots)

---

## 1. Como funciona

```mermaid
flowchart LR
  hosts[Hosts monitorados]
  probe[ping_exporter]
  vm[VictoriaMetrics]
  rules[vmalert]
  am[Alertmanager]
  ntfy[ntfy]
  sub[toast-subscriber no WSL]
  toast[Toast do Windows]
  graf[Grafana]
  probe -->|"ICMP a cada 2 s"| hosts
  vm -->|"coleta a cada 15 s"| probe
  rules -->|"consulta a cada 30 s"| vm
  graf --> vm
  rules --> am
  am -->|webhook| ntfy
  sub -->|assina o tópico| ntfy
  sub --> toast
```

Tudo, exceto o `toast-subscriber`, roda como pods no namespace `netmon` do minikube. O `toast-subscriber` roda fora do cluster, no WSL, porque precisa falar com o Windows.

| Componente | Função |
| --- | --- |
| `ping_exporter` | Envia ICMP contínuo a cada host (a cada 2 s) e expõe perda e RTT em `/metrics` |
| VictoriaMetrics | Coleta as métricas a cada 15 s e guarda 7 dias (volume de 1 Gi; poucos MB na prática) |
| vmalert | Avalia as regras de alerta a cada 30 s |
| Alertmanager | Agrupa, inibe e repete alertas; envia por webhook ao ntfy |
| ntfy | Recebe o webhook e serve o tópico `netmon-alerts` |
| Grafana | Gráficos de perda e latência por host (sem login, só acessível em `localhost`) |
| `toast-subscriber.sh` | Fica ouvindo o tópico do ntfy e chama o `toast.ps1` via `powershell.exe` |

### Métricas

O `ping_exporter` calcula perda e RTT sobre uma **janela deslizante** de 60 pacotes (2 s × 60 = ~2 min):

- `ping_loss_ratio`: perda de 0 a 1 na janela (granularidade de ~1,7%).
- `ping_rtt_mean_seconds`: RTT médio na janela.
- Rótulos de cada série: `target` (IP), `nome`, `local` e `ip`.

### Alertas padrão

Definidos em [`config/alerts.yaml`](config/alerts.yaml). O valor da coluna "Duração" é o tempo que a condição precisa se manter antes de o alerta abrir.

| Alerta | Condição | Duração |
| --- | --- | --- |
| `HostUnreachable` | perda = 100% | 2 min |
| `HighPacketLoss` | perda > 20% | 5 min |
| `HighLatency` | RTT médio > 250 ms (com o host respondendo) | 5 min |
| `LatencyAnomaly` | RTT > 2× a média das últimas 6 h e > 50 ms | 10 min |
| `ProbeDown` | o próprio `ping_exporter` parou de ser coletado | 2 min |

`HostUnreachable` inibe `HighPacketLoss`, `HighLatency` e `LatencyAnomaly` do mesmo host (um host fora do ar já explica os demais). Os limites são globais, iguais para todos os hosts.

### Tempos esperados

- **Abertura:** um host que cai leva ~2 min para a janela de perda chegar a 100% e mais 2 min do `for`, ou seja, **~4 a 5 min** até o toast. Para detectar mais rápido, reduza `history-size` em `targets.yaml` ou o `for` em `alerts.yaml`.
- **Resolução:** basta uma resposta entrar na janela para a perda sair de 100%; o toast de resolvido chega em **~1 min**.

### Notificações

- Os alertas são **agrupados por tipo** (`group_by: alertname`): um problema que atinge vários hosts gera **um único toast** listando todos.
- Cada alerta gera um toast ao **abrir** e outro ao **resolver** (estilo problema/resolvido do Zabbix).
- Enquanto o alerta continuar ativo, ele é **repetido a cada 15 min**.
- O toast fica na tela até você clicar em "Dismiss" (isso só fecha o toast; não afeta o alerta).

---

## 2. Requisitos

O monitor roda no **WSL2**, dentro de um cluster minikube com o driver Docker. O toast usa o Windows via interop do WSL.

### Máquina

| Item | Requisito |
| --- | --- |
| Windows | 10 (22H2 ou superior) ou 11, com WSL2. Notificações do Windows ligadas e sem modo "Não perturbe" (senão o toast vai só para a Central de Ações) |
| WSL | Versão com suporte a systemd (`wsl --version`; atualize com `wsl --update`). Distro em WSL2 com `systemd=true` |
| Recursos | WSL com **pelo menos 4 GiB de RAM livres** e 2 CPUs (o nó do minikube usa 3 GiB). Cerca de **5 GB de disco** livres para imagens e cluster |
| Rede | Saída para a internet (imagens de `docker.io`) e **ICMP de saída liberado** até os hosts monitorados |

### Distribuição Linux no WSL

| Distribuição | Situação |
| --- | --- |
| AlmaLinux 9 (também RHEL, Rocky, Fedora) | **Validada**: é onde este monitor foi implantado |
| Debian 12 / Ubuntu 22.04 ou superior | Compatível; mesmos passos com `apt`. Não testada aqui |

### Software no WSL

| Programa | Para quê | Versão validada |
| --- | --- | --- |
| Docker Engine | Driver do minikube | 29.10 |
| minikube | Cluster Kubernetes local | 1.39 |
| kubectl | Falar com o cluster (já traz o kustomize) | 1.37 (use a mesma série do cluster, ±1) |
| `jq`, `curl`, `tar`, `base64` | Usados pelos scripts | qualquer versão recente |
| `bash` | Interpretador dos scripts | 5.x |
| `powershell.exe` e `wslpath` | Toast do Windows (já vêm com o WSL) | n/d |

Imagens usadas (todas no Docker Hub), fixadas em `manifests/`: `czerwonk/ping_exporter`, `victoriametrics/victoria-metrics`, `victoriametrics/vmalert`, `prom/alertmanager`, `binwiederhier/ntfy`, `grafana/grafana` e `busybox` (só no teste de ICMP).

Consumo do monitor: ~300 MiB de memória em requests (limites somam ~1 GiB). O nó do minikube inteiro (control plane + netmon) ficou em ~2 GiB nesta máquina.

---

## 3. Instalação passo a passo

Os comandos das etapas 1 a 7 rodam **dentro do WSL**, no terminal da distro. A etapa 0 roda no PowerShell do Windows.

### Etapa 0: preparar o WSL (Windows)

1. Confirme que a distro está em WSL2 e atualize o WSL:

   ```powershell
   wsl --update
   wsl -l -v
   ```

   A coluna `VERSION` da distro deve ser `2`.

2. Dentro da distro, habilite o systemd (o Docker e o minikube dependem dele). Edite `/etc/wsl.conf`:

   ```ini
   [boot]
   systemd=true
   ```

3. Reinicie o WSL para valer:

   ```powershell
   wsl --shutdown
   ```

4. Se o WSL tiver pouca memória (`free -m` com menos de 4 GiB livres), crie `%UserProfile%\.wslconfig` e rode `wsl --shutdown` de novo:

   ```ini
   [wsl2]
   memory=6GB
   processors=4
   ```

### Etapa 1: pacotes básicos

AlmaLinux / RHEL / Rocky / Fedora:

```bash
sudo dnf install -y jq curl tar
```

Debian / Ubuntu:

```bash
sudo apt-get update
sudo apt-get install -y jq curl tar ca-certificates
```

### Etapa 2: instalar o Docker Engine

AlmaLinux / RHEL / Rocky:

```bash
sudo dnf install -y dnf-plugins-core
sudo dnf config-manager --add-repo https://download.docker.com/linux/rhel/docker-ce.repo
sudo dnf install -y docker-ce docker-ce-cli containerd.io
```

Debian / Ubuntu (repositório oficial do Docker):

```bash
sudo install -m 0755 -d /etc/apt/keyrings
. /etc/os-release
sudo curl -fsSL "https://download.docker.com/linux/${ID}/gpg" -o /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/${ID} ${UBUNTU_CODENAME:-$VERSION_CODENAME} stable" \
  | sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io
```

Nas duas famílias, depois de instalar:

```bash
sudo systemctl enable --now docker
sudo usermod -aG docker "$USER"
```

Feche e reabra o terminal do WSL (ou rode `wsl --terminate <distro>` no Windows) para o grupo `docker` valer. Teste:

```bash
docker run --rm hello-world
```

### Etapa 3: instalar o kubectl

```bash
curl -fsSLO "https://dl.k8s.io/release/$(curl -fsSL https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
sudo install -m 0755 kubectl /usr/local/bin/kubectl && rm kubectl
kubectl version --client
```

### Etapa 4: instalar o minikube e criar o cluster

1. Instale o binário:

   ```bash
   curl -fsSLO https://github.com/kubernetes/minikube/releases/latest/download/minikube-linux-amd64
   sudo install -m 0755 minikube-linux-amd64 /usr/local/bin/minikube && rm minikube-linux-amd64
   minikube version
   ```

2. Crie o cluster com o driver Docker (3 GiB e 2 CPUs são suficientes):

   ```bash
   minikube start --driver=docker --memory=3072 --cpus=2
   ```

   A primeira vez baixa as imagens do Kubernetes e leva alguns minutos.

3. Confirme:

   ```bash
   minikube status
   kubectl get nodes
   ```

   O nó deve aparecer como `Ready` e o contexto do `kubectl` deve ser `minikube`.

> Se o cluster já existir, pule esta etapa: o `install.sh` inicia o minikube sozinho quando ele estiver parado. O driver, a memória e as CPUs só são definidos na **criação** do cluster; para mudar depois, é preciso `minikube delete` e criar de novo.

### Etapa 5: obter o repositório

Clone este repositório (é privado). Neste ambiente ele fica em `~/repos/netmon` no WSL. Entre nele:

```bash
cd ~/repos/netmon
```

Os scripts são `bash` e precisam de finais de linha LF. O `.gitattributes` deste diretório força LF mesmo com `core.autocrlf=true` no Windows; se aparecer `bad interpreter` ou `^M`, refaça o checkout dos `.sh`.

### Etapa 6: levantar o netmon

```bash
bash scripts/install.sh
```

O script é idempotente e faz, nesta ordem:

1. inicia o minikube, se estiver parado;
2. avisa se o nó tiver pouca memória alocável;
3. testa se um pod do cluster consegue enviar ICMP (`ping` em `1.1.1.1`);
4. aplica os manifestos (`kubectl apply -k .`);
5. espera todos os pods ficarem prontos;
6. confere que as métricas de ping chegaram ao VictoriaMetrics e informa quantos alvos respondem.

Ao final, a saída é parecida com:

```
Alvos monitorados: 17 | respondendo ao ping: 17
```

Opções do `install.sh`:

| Opção | Efeito |
| --- | --- |
| `--skip-icmp-check` | Pula o teste de ICMP do passo 3 |
| `NETMON_ICMP_TARGET=<host>` | Muda o destino do teste de ICMP (padrão `1.1.1.1`) |
| `NETMON_CONTEXT=<perfil>` | Usa outro perfil/contexto do minikube (padrão `minikube`) |

### Etapa 7: abrir o acesso e testar

1. Suba os port-forwards e o assinante de toast:

   ```bash
   bash scripts/open.sh start
   ```

2. Abra o Grafana no navegador do Windows: <http://localhost:3000> (abre direto no dashboard "Netmon").

3. Dispare um alerta de teste para validar o caminho completo (Alertmanager → ntfy → toast):

   ```bash
   bash scripts/test-alert.sh
   ```

   Você deve receber um toast de alerta em ~15 s e um de "Resolved" cerca de 1 min depois.

Pronto. A partir daqui o monitoramento já está ativo.

---

## 4. Configuração e edição

Toda a configuração é um arquivo versionado em `config/` (ou um manifesto em `manifests/`). **Depois de editar, aplique com:**

```bash
bash scripts/install.sh
```

O kustomize gera um novo ConfigMap (com hash no nome) a cada mudança em `config/`, e o `apply` reinicia só o componente afetado. Para aplicar sem refazer os testes, use `kubectl --context minikube apply -k .`.

### Onde mudar cada coisa

| O que | Arquivo | Campo |
| --- | --- | --- |
| Hosts monitorados | [`config/targets.yaml`](config/targets.yaml) | `targets` |
| Frequência do ping, janela, timeout | [`config/targets.yaml`](config/targets.yaml) | `ping.interval`, `history-size`, `timeout` |
| Limites e durações dos alertas | [`config/alerts.yaml`](config/alerts.yaml) | `expr` e `for` de cada regra |
| Agrupamento e repetição das notificações | [`config/alertmanager.yml`](config/alertmanager.yml) | `group_by`, `repeat_interval` |
| Quais alertas inibem outros | [`config/alertmanager.yml`](config/alertmanager.yml) | `inhibit_rules` |
| Intervalo de coleta | [`config/scrape-cluster.yml`](config/scrape-cluster.yml) | `scrape_interval` |
| Retenção das métricas | [`manifests/victoriametrics.yaml`](manifests/victoriametrics.yaml) | `-retentionPeriod` |
| Dashboard do Grafana | [`config/grafana/netmon.json`](config/grafana/netmon.json) | JSON do dashboard |
| Versões das imagens | `manifests/*.yaml` | `image:` |

### Adicionar, desativar e remover hosts

Cada alvo é um bloco com o IP em `host` e dois rótulos: `nome` (aparece no Grafana e nos alertas) e `local` (agrupamento):

```yaml
targets:
  - host: 200.0.113.10
    nome: meu-roteador
    local: matriz
```

- **Adicionar:** acrescente o bloco e rode `install.sh`.
- **Desativar sem apagar:** comente o bloco inteiro (as 3 linhas) e deixe uma nota do motivo. O `ping_exporter` não tem um campo "desativado"; o que está na lista é pingado. Para reativar, descomente. Os dois switches do POP-RJ estão assim hoje.
- **Remover:** apague o bloco. O histórico do host continua nos gráficos até expirar (7 dias).

> Um host que não responde a ping gera alerta `HostUnreachable` permanente. Desative-o ou remova-o em vez de conviver com o alerta.

### Ajustar limites dos alertas

Edite o `expr` (limite) e o `for` (tempo que a condição precisa durar) em [`config/alerts.yaml`](config/alerts.yaml). Por exemplo, trocar `ping_loss_ratio > 0.20` por `> 0.10` alerta com mais de 10% de perda. Os limites valem para todos os hosts. Para um limite diferente por host, é preciso criar uma regra separada filtrando por `target` ou `nome`, por exemplo `ping_loss_ratio{nome="meu-roteador"} > 0.5`.

### Ajustar a repetição

Em [`config/alertmanager.yml`](config/alertmanager.yml):

- `repeat_interval: 15m`: de quanto em quanto tempo um alerta ainda ativo é reenviado.
- `group_by: ["alertname"]`: um toast por tipo de alerta. Para um toast por host, use `["alertname", "instance"]`.
- `group_wait` e `group_interval`: quanto o Alertmanager espera para juntar alertas antes de enviar o primeiro e os seguintes.

### Dashboard do Grafana

O dashboard é provisionado do arquivo `config/grafana/netmon.json`, então **alterações feitas na interface não são salvas**. Para mudar o dashboard de forma permanente: edite na interface, exporte o JSON (Compartilhar > Exportar) e substitua o arquivo no repositório.

---

## 5. Operação do dia a dia

Todos os comandos rodam no WSL, a partir da raiz do repositório.

### Acesso e notificações

```bash
bash scripts/open.sh start    # sobe port-forwards (Grafana 3000, ntfy 8080) e o assinante de toast
bash scripts/open.sh status   # mostra o que está rodando
bash scripts/open.sh stop     # para tudo
```

O `open.sh start` precisa ser repetido **depois de reiniciar o WSL ou o Windows**. Sem ele, com o cluster no ar, o monitoramento e os alertas continuam funcionando, mas **os toasts não chegam ao Windows** e o Grafana fica sem acesso. Logs em `.state/` (`pf-grafana.log`, `pf-ntfy.log`, `toast.log`); o `toast.log` registra cada alerta recebido.

### Ver o estado

Pods:

```bash
kubectl --context minikube -n netmon get pods
```

Perda atual de cada host:

```bash
kubectl --context minikube get --raw '/api/v1/namespaces/netmon/services/http:victoriametrics:8428/proxy/api/v1/query?query=ping_loss_ratio' \
  | jq -r '.data.result[] | "\(.metric.nome)\t\(.metric.target)\t\(.value[1]|tonumber*100|round)%"' | sort
```

Alertas ativos (vazio = nenhum):

```bash
kubectl --context minikube get --raw '/api/v1/namespaces/netmon/services/http:alertmanager:9093/proxy/api/v2/alerts?active=true&silenced=false&inhibited=false' \
  | jq -r '.[] | "\(.labels.alertname)\t\(.labels.instance)"'
```

Estado das regras:

```bash
kubectl --context minikube get --raw '/api/v1/namespaces/netmon/services/http:vmalert:8880/proxy/api/v1/rules' \
  | jq -r '.data.groups[].rules[] | "\(.name)\t\(.state)"'
```

Logs de um componente (`ping-exporter`, `victoriametrics`, `vmalert`, `alertmanager`, `ntfy`, `grafana`):

```bash
kubectl --context minikube -n netmon logs deploy/ping-exporter --tail=50
```

### Silenciar alertas (manutenção programada)

Silencia um tipo de alerta por um tempo, sem mexer na configuração:

```bash
kubectl --context minikube -n netmon exec deploy/alertmanager -- \
  amtool silence add alertname=HostUnreachable instance=meu-roteador \
  --duration=2h --comment="troca do equipamento" --author=carlos \
  --alertmanager.url=http://localhost:9093
```

Para listar e encerrar um silêncio antes do prazo:

```bash
kubectl --context minikube -n netmon exec deploy/alertmanager -- amtool silence query --alertmanager.url=http://localhost:9093
kubectl --context minikube -n netmon exec deploy/alertmanager -- amtool silence expire <ID> --alertmanager.url=http://localhost:9093
```

### Rotina após reiniciar o computador

1. O Docker sobe junto com o WSL (systemd), mas **o cluster do minikube não sobe sozinho**. Inicie-o com `minikube start` (ou rode o `install.sh`, que faz isso).
2. Rode `bash scripts/open.sh start` para voltar a receber toasts e abrir o Grafana.

Com o cluster parado não há monitoramento nem alertas. O histórico de métricas fica em um volume do cluster e sobrevive a `minikube stop`/`start`; some apenas com `minikube delete`.

---

## 6. Atualizar, reinstalar e desinstalar

### Atualizar a configuração ou uma imagem

Edite o arquivo (ver [seção 4](#4-configuração-e-edição)) e rode `bash scripts/install.sh`.

### Reinstalar o minikube do zero

```bash
minikube delete
minikube start --driver=docker --memory=3072 --cpus=2
bash scripts/install.sh
bash scripts/open.sh start
```

O histórico de métricas é perdido; hosts, alertas e dashboard voltam sozinhos, porque estão no repositório.

### Desinstalar só o netmon (mantendo o minikube)

```bash
bash scripts/open.sh stop
kubectl --context minikube delete -k .
```

Isso remove o namespace `netmon`, incluindo o volume com o histórico.

---

## 7. Problemas comuns

| Sintoma | Causa provável | O que fazer |
| --- | --- | --- |
| `install.sh` falha no teste de ICMP | A rede do WSL/Docker bloqueia ICMP de saída | Teste com `NETMON_ICMP_TARGET=<host que responde ping>`; se for firewall, libere ICMP de saída |
| `permission denied` no Docker | Usuário fora do grupo `docker` | `sudo usermod -aG docker "$USER"` e reabra o terminal |
| `minikube start` falha com Docker parado | systemd desligado ou Docker inativo | Confira `systemd=true` em `/etc/wsl.conf`, rode `wsl --shutdown` e `sudo systemctl enable --now docker` |
| Depois de reiniciar, nenhum alerta chega | O cluster do minikube não sobe sozinho | `minikube start` (ou `install.sh`) e depois `open.sh start` |
| `bad interpreter` / `^M` nos scripts | Finais de linha CRLF | Refaça o checkout dos `.sh` (o `.gitattributes` força LF) |
| Todos os hosts em 100% de perda | Host realmente fora do ar, ou firewall | Veja `kubectl --context minikube -n netmon logs deploy/ping-exporter` e teste `ping` direto no WSL |
| Perda alta em todos os hosts, mas o ping manual do WSL está limpo | Perda no caminho do WSL, ou janela de perda ainda enchendo após reinício | Aguarde ~2 min; compare com um host próximo, como o ACX |
| Grafana não abre em `localhost:3000` | `open.sh` parado | `bash scripts/open.sh start`; confira `.state/pf-grafana.log` |
| Alerta aparece no Alertmanager mas não vira toast | Assinante parado ou `powershell.exe` inacessível | `open.sh status`; leia `.state/toast.log`; confira o interop do WSL (`command -v powershell.exe`) |
| Toast não aparece, só na Central de Ações | Modo "Não perturbe" / Assistente de foco do Windows | Desative o modo ou permita notificações do Windows PowerShell |
| Host sem resposta a ping gera alerta permanente | Equipamento não responde a ICMP | Desative o host em `targets.yaml` (ver seção 4) |
| Pod com `ImagePullBackOff` | Sem acesso ao Docker Hub | Verifique a saída para a internet e rode `install.sh` de novo |

---

## 8. Estrutura do diretório

```
netmon/                        # raiz deste repositorio
  kustomization.yaml          # kubectl apply -k .
  manifests/                  # Deployments, Services e o volume do VictoriaMetrics
  config/
    targets.yaml              # hosts e parâmetros do ping_exporter
    alerts.yaml               # regras de alerta (vmalert)
    alertmanager.yml          # agrupamento, repetição e envio ao ntfy
    scrape-cluster.yml        # coleta do VictoriaMetrics
    grafana/                  # datasource, provider e dashboard
  scripts/
    install.sh                # instala/reinstala (idempotente)
    open.sh                   # start | stop | status do acesso local
    port-forward-loop.sh      # port-forward que reconecta sozinho
    toast-subscriber.sh       # assina o ntfy e chama o toast
    toast.ps1                 # mostra o toast no Windows
    test-alert.sh             # alerta de teste ponta a ponta
  .state/                     # PIDs e logs locais (ignorado pelo Git)
```

## Screenshots

<img width="1577" height="913" alt="image" src="https://github.com/user-attachments/assets/56fa7155-f3c5-476c-bffa-8c30f493f6c0" />

<img width="1577" height="913" alt="image" src="https://github.com/user-attachments/assets/f58cff56-f7a2-4fd2-aa98-b93412247ce2" />


