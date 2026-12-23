# Guess Game no Kubernetes (k3d) — Unidade 2

Reimplementação, em Kubernetes, da estrutura Docker Compose da Unidade 1 para o jogo de adivinhação
(<https://github.com/fams/guess_game>): backend Flask, banco Postgres e NGINX servindo o frontend React
e atuando como proxy reverso.
**O código-fonte da aplicação não foi alterado.** Tudo o que é de Kubernetes está em [`k8s/`](k8s/).

> A documentação da Unidade 1 (Docker Compose) foi mantida em [`docs/README-unidade1-docker.md`](docs/README-unidade1-docker.md).

## 🔗 URL de acesso

**http://localhost:8080** (veja o [passo 4](#4-acessar-o-jogo) para as duas formas de expor essa porta)

## Arquitetura

```
                      ┌──────────────────────── namespace guess-game ───────────────────────────┐
 Navegador            │                                                                         │
    │  :8080          │  Service frontend (NodePort 30080)                                      │
    └──► port-forward │        │                                                                │
         ou NodePort ─┼──► Pods frontend x2 (NGINX + React)                                     │
                      │        │  /      → arquivos estáticos do React                          │
                      │        │  /api/* → http://backend:5000                                  │
                      │        ▼                                                                │
                      │  Service backend (ClusterIP :5000)  ← balanceia entre os Pods          │
                      │        │                                                                │
                      │        ▼                                                                │
                      │  Pods backend (Flask)  2 a 6 réplicas, controladas pelo HPA            │
                      │        │                                                                │
                      │        ▼                                                                │
                      │  Service db (headless :5432) ──► StatefulSet db-0 (Postgres 16)         │
                      │                                        │                                │
                      │                                        ▼                                │
                      │                                  PVC pgdata (1Gi, local-path)           │
                      └─────────────────────────────────────────────────────────────────────────┘
```

## Componentes instalados

Todos ficam no namespace `guess-game`.

| Objeto | Nome | Função |
|---|---|---|
| Namespace | `guess-game` | Isola todos os recursos do projeto; apagar o namespace remove tudo. |
| Secret | `db-credentials` | Usuário, senha e nome do banco. Lido pelo Postgres e pelo backend (nada de senha dentro dos Deployments). |
| ConfigMap | `db-init-<hash>` | Script SQL que cria a tabela `game` na primeira inicialização do banco. |
| ConfigMap | `nginx-conf-<hash>` | Configuração do NGINX para Kubernetes (proxy `/api` → Service `backend`). Montada sobre a configuração da imagem. |
| StatefulSet | `db` (1 réplica) | Postgres 16 com identidade estável e volume próprio. |
| PersistentVolumeClaim | `pgdata-db-0` | Criado pelo `volumeClaimTemplates` do StatefulSet (1Gi, StorageClass padrão `local-path` do k3s). Guarda os dados do jogo. |
| Service | `db` (headless) | Nome DNS estável do banco: `db:5432`. |
| Deployment | `backend` | Aplicação Flask. Sem `replicas` fixo: o HPA decide. Probes em `/health`, `RollingUpdate` com `maxUnavailable: 0`, `initContainer` que espera o Postgres. |
| Service | `backend` (ClusterIP) | Endereço interno `backend:5000`; distribui as conexões entre os Pods prontos. |
| HorizontalPodAutoscaler | `backend` | Escala o backend de **2 a 6 réplicas** mantendo ~50% de uso de CPU. |
| Deployment | `frontend` (2 réplicas) | NGINX com o build do React e o proxy reverso. |
| Service | `frontend` (NodePort 30080) | Porta de entrada do sistema. |

Já presentes no k3s/k3d e usados pelo projeto: **metrics-server** (métricas de CPU para o HPA) e **local-path-provisioner** (cria o volume do banco).

### Equivalência com a Unidade 1 (Docker Compose)

| Docker Compose | Kubernetes |
|---|---|
| `services` + `build` | Imagens publicadas no Docker Hub (não há build no cluster) |
| `restart: unless-stopped` | Deployment/StatefulSet recriam Pods que caem; `livenessProbe` reinicia containers travados |
| `healthcheck` + `depends_on` | `readinessProbe`/`livenessProbe` + `initContainer wait-for-db` |
| `deploy.replicas` + NGINX com DNS do Docker | `HPA` + `Service backend` (o próprio Kubernetes balanceia) |
| volume `pgdata` | `PersistentVolumeClaim` via `volumeClaimTemplates` |
| redes `app_net` / `db_net` | DNS de Services; só o `frontend` é exposto fora do cluster |
| `.env` (versões) | `images:` em `k8s/kustomization.yaml` |

## Estrutura do repositório

```
├── README.md
├── Dockerfile.backend / Dockerfile.frontend     # usados uma vez, para publicar as imagens
├── docs/README-unidade1-docker.md               # documentação da Unidade 1
└── k8s/
    ├── kustomization.yaml                       # ponto único: imagens, versões e geradores de ConfigMap
    ├── namespace.yaml  secret.yaml  db.yaml  backend.yaml  hpa.yaml  frontend.yaml
    ├── config/nginx-default.conf  config/init.sql
    ├── extras/load-generator.yaml               # gerador de carga para testar o HPA
    └── helm/guess-game/                         # (bônus) o mesmo sistema como Helm Chart
```

## Pré-requisitos

- Cluster **k3d** (o da máquina do curso) e `kubectl` apontando para ele.
- Imagens publicadas e **públicas** no Docker Hub (seção seguinte). Quem avalia **não precisa** reconstruir nada.

## Imagens no Docker Hub

As imagens abaixo já estão publicadas (basta usar):

- `angelicanieves/guess-game-backend:1.0.0`
- `angelicanieves/guess-game-frontend:1.0.0`

<details>
<summary>Como foram construídas e publicadas (só é necessário para gerar novas versões)</summary>

Na raiz do repositório, com o Docker Desktop aberto:

```powershell
docker login
docker build -f Dockerfile.backend  -t angelicanieves/guess-game-backend:1.0.0  .
docker build -f Dockerfile.frontend -t angelicanieves/guess-game-frontend:1.0.0 .
docker push angelicanieves/guess-game-backend:1.0.0
docker push angelicanieves/guess-game-frontend:1.0.0
```

O frontend é compilado com `REACT_APP_BACKEND_URL=/api` (valor padrão do Dockerfile): o navegador chama a mesma origem do NGINX, que encaminha para o backend.
</details>

## Instalação passo a passo

### 1. Cluster

```bash
k3d cluster list                      # se já existir um cluster, use-o e pule para o passo 2
k3d cluster create guess-game --agents 1 -p "8080:30080@server:0"
kubectl get nodes                     # todos "Ready"
```

O `-p "8080:30080@server:0"` publica o NodePort 30080 na porta 8080 da máquina (necessário só para o acesso via NodePort; com `port-forward` não faz diferença).

### 2. Obter o projeto

```bash
git clone https://github.com/angelicanieves/guess-game-k8s.git
cd guess-game-k8s
```

### 3. Instalar

```bash
kubectl apply -k k8s
kubectl -n guess-game rollout status statefulset/db
kubectl -n guess-game rollout status deployment/backend
kubectl -n guess-game rollout status deployment/frontend
kubectl -n guess-game get pods,svc,hpa
```

Resultado esperado: `db-0` e os Pods `backend` e `frontend` em `Running` / `1/1`, e o HPA `backend` com `MINPODS 2`.
O HPA pode mostrar `<unknown>` nos primeiros 1 a 2 minutos, até o metrics-server coletar as primeiras métricas.

### 4. Acessar o jogo

**Opção A — port-forward** (funciona em qualquer cluster). Deixe rodando em um terminal:

```bash
kubectl -n guess-game port-forward svc/frontend 8080:80
```

**Opção B — NodePort** (se o cluster foi criado com `-p "8080:30080@server:0"`): nada a fazer.

Em ambos os casos, abra **http://localhost:8080**. Na tela *Creator* digite uma frase secreta e guarde o `game_id`; na tela *Breaker* informe o `game_id` e tente adivinhar.

> Se o navegador estiver fora da VM do curso, use `kubectl -n guess-game port-forward --address 0.0.0.0 svc/frontend 8080:80` e acesse pelo IP da VM.

## Verificações

### Balanceamento de carga

```bash
for i in $(seq 1 12); do curl -s "http://localhost:8080/api/health?teste=balanceamento" > /dev/null; done
for p in $(kubectl -n guess-game get pods -l app.kubernetes.io/name=backend -o name); do
  echo "$p: $(kubectl -n guess-game logs $p | grep -c 'teste=balanceamento') requisições"
done
```

As 12 requisições aparecem distribuídas entre os Pods do backend (o Service sorteia o Pod a cada conexão, então a divisão não é exatamente igual).

### Autoscaling (HPA)

Terminal 1 — acompanhe:

```bash
kubectl -n guess-game get hpa backend -w
```

Terminal 2 — gere carga e acompanhe os Pods:

```bash
kubectl apply -f k8s/extras/load-generator.yaml
kubectl -n guess-game get pods -l app.kubernetes.io/name=backend -w
```

Em cerca de 1 a 2 minutos a coluna `TARGETS` passa de 50% e `REPLICAS` sobe (máximo 6). Para encerrar:

```bash
kubectl delete -f k8s/extras/load-generator.yaml
```

Sem carga, o número de réplicas volta para 2 após alguns minutos (janela de estabilização de 60 s configurada no HPA, mais o ciclo de reavaliação). Uso de CPU atual: `kubectl -n guess-game top pods`.

### Resiliência

```bash
kubectl -n guess-game delete pod -l app.kubernetes.io/name=backend --wait=false   # derruba todos os backends
kubectl -n guess-game get pods -w                                                  # voltam sozinhos
```

### Persistência do banco

Crie um jogo e anote o `game_id`; depois:

```bash
kubectl -n guess-game delete pod db-0
kubectl -n guess-game get pods -w          # db-0 volta, reanexando o mesmo PVC
```

Quando `db-0` estiver `1/1`, o mesmo `game_id` continua funcionando na tela *Breaker*. Os dados só são apagados se o PVC for removido (`kubectl delete namespace guess-game` apaga tudo, inclusive o PVC).

## Como atualizar os componentes

Todas as versões ficam em [`k8s/kustomization.yaml`](k8s/kustomization.yaml), na seção `images:`.

| Componente | O que trocar | Comando |
|---|---|---|
| Backend | `newTag` de `guess-game-backend` | `kubectl apply -k k8s` |
| Frontend | `newTag` de `guess-game-frontend` | `kubectl apply -k k8s` |
| Postgres | `newTag` de `postgres` | `kubectl apply -k k8s` |
| Config do NGINX | editar `k8s/config/nginx-default.conf` | `kubectl apply -k k8s` (o hash no nome do ConfigMap força novo rollout) |

Acompanhe com `kubectl -n guess-game rollout status deployment/backend`. A atualização é gradual (`maxUnavailable: 0`), sem derrubar o serviço. Para voltar a versão anterior:

```bash
kubectl -n guess-game rollout undo deployment/backend
```

> ⚠️ **Postgres:** trocar a versão *minor* é direto. Trocar de versão *major* (16 → 17) exige migração dos dados (`pg_dump`/`pg_restore`), porque o formato do diretório de dados muda.

## Bônus: Helm Chart

O mesmo sistema está empacotado em [`k8s/helm/guess-game`](k8s/helm/guess-game). Use **um dos dois** métodos (kustomize ou Helm) por vez, pois os objetos têm os mesmos nomes e o NodePort é o mesmo. Se usou `kubectl apply -k`, remova antes com `kubectl delete -k k8s`.

```bash
helm install guess-game k8s/helm/guess-game \
  --namespace guess-game --create-namespace \
  --set dockerhubUser=angelicanieves
kubectl -n guess-game rollout status deployment/frontend
```

Acesso: igual ao [passo 4](#4-acessar-o-jogo). Atualizar uma versão e remover:

```bash
helm upgrade guess-game k8s/helm/guess-game -n guess-game \
  --set dockerhubUser=angelicanieves --set backend.image.tag=1.0.1
helm rollback guess-game 1 -n guess-game
helm uninstall guess-game -n guess-game
```

Os valores configuráveis (réplicas, limites do HPA, recursos, tamanho do volume, credenciais) estão em `values.yaml`.

## Decisões de design

- **Banco como StatefulSet + PVC.** Garante identidade e volume estáveis; o `PGDATA` usa uma subpasta do volume para evitar o erro de diretório não vazio (`lost+found`).
- **Tabela criada no `initdb`.** O backend cria a tabela ao iniciar; com várias réplicas subindo juntas isso pode gerar disputa. O `init.sql` cria a tabela antes (com a mesma definição), então o `CREATE TABLE IF NOT EXISTS` do backend não faz nada.
- **Balanceamento pelo Service.** Na Unidade 1 o NGINX resolvia os IPs das réplicas pelo DNS do Docker. No Kubernetes o Service `backend` já distribui entre os Pods prontos, inclusive os criados pelo HPA, então o NGINX só aponta para `backend:5000`.
- **Configuração do NGINX em ConfigMap.** A imagem do frontend é a mesma da Unidade 1; a configuração de Kubernetes é montada por cima, sem rebuild.
- **HPA exige `requests` de CPU.** O backend declara `cpu: 100m`; 50% de utilização equivale a 50m por Pod.
- **Sem `replicas` no Deployment do backend**, para que um novo `kubectl apply` não brigue com o HPA.
- **`readinessProbe` em `/health`**: um Pod só recebe tráfego depois de conectar ao banco. O `initContainer` evita reinícios enquanto o Postgres ainda sobe.
- **Segredo separado do manifesto das aplicações.** Os valores são de demonstração (os mesmos da Unidade 1); em produção use um gerenciador de segredos.
- **Frontend como NodePort.** Funciona com `port-forward` e, no k3d, com o mapeamento de porta do cluster, sem exigir ingress-controller.

## Solução de problemas

| Sintoma | Causa provável / ação |
|---|---|
| `ImagePullBackOff` / `ErrImagePull` | Usuário do Docker Hub errado em `kustomization.yaml` ou repositório privado. Confira com `kubectl -n guess-game describe pod <pod>`. |
| HPA com `<unknown>` | O metrics-server ainda está coletando; aguarde 1 a 2 minutos. Teste com `kubectl top nodes`. |
| `port-forward` diz que a porta está em uso | Use outra porta local (`8081:80`) e acesse `http://localhost:8081`. |
| Página abre, mas criar jogo falha | `kubectl -n guess-game logs deployment/backend` e `kubectl -n guess-game get pods`. |
| Reiniciar do zero | `kubectl delete namespace guess-game` e repita o passo 3 (apaga também os dados). |
