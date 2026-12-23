# Guess Game — Docker Compose

Estrutura em containers para o jogo de adivinhação (<https://github.com/fams/guess_game>):
backend Flask, banco Postgres e NGINX (proxy reverso + frontend React).
**Nenhum arquivo do código-fonte original foi alterado.** Foram adicionados apenas arquivos de infraestrutura.

## 🔗 URL de acesso

Depois de `docker compose up -d --build`, abra: **http://localhost:8080**

(A porta pode ser trocada em `HTTP_PORT` no arquivo `.env`.)

## Arquitetura

```
 Navegador ──► :8080 ──► [ frontend (NGINX) ] ── /      → arquivos estáticos do React
                               │
                               └── /api/*  ──► [ backend x3 (Flask) ] ──► [ db (Postgres) ]
                                  (round-robin)                                 │
                                                                          volume pgdata
```

| Serviço    | Imagem                     | Função                                                           |
|------------|----------------------------|------------------------------------------------------------------|
| `frontend` | build local sobre `nginx`  | Serve o React e faz proxy reverso/balanceamento de `/api/*`      |
| `backend`  | build local sobre `python` | Aplicação Flask (3 réplicas por padrão)                          |
| `db`       | `postgres:16`              | Armazena os jogos; dados no volume nomeado `pgdata`              |

## Decisões de design

- **Um único ponto de entrada.** Só o NGINX publica porta no host. Backend e banco não ficam expostos.
- **Duas redes.** `app_net` (nginx ↔ backend) e `db_net` (backend ↔ db). O NGINX não alcança o banco e o banco não é visível de fora.
- **Frontend com build multi-stage.** Node 18.17.0 compila o React; a imagem final contém só NGINX + arquivos estáticos (pequena, sem Node).
- **`REACT_APP_BACKEND_URL=/api`.** No React essa variável é embutida no bundle em tempo de build. Usando um caminho relativo, o navegador chama a mesma origem do NGINX, que encaminha para o backend: sem CORS e sem depender de hostname/porta.
- **Balanceamento de carga.** O backend roda com `deploy.replicas` (padrão 3). O DNS interno do Docker resolve `backend` para o IP de todas as réplicas, e o NGINX distribui as requisições em *round-robin*. O `resolver 127.0.0.11 valid=5s` faz o NGINX re-resolver o nome continuamente. Assim, uma réplica que reinicia (e muda de IP) ou uma nova réplica entra no balanceamento sem reiniciar o NGINX. Se uma réplica falhar durante a requisição, o `proxy_next_upstream` tenta outra.
- **Persistência.** O Postgres grava em um volume nomeado (`pgdata`) separado do container: `docker compose down` não apaga os dados (só `down -v` apaga).
- **Resiliência.** Todos os serviços têm `restart: unless-stopped` e `healthcheck`. O backend só inicia depois que o Postgres está saudável (`depends_on: condition: service_healthy`).
- **Backend sem alterações.** O container usa as mesmas variáveis de ambiente do `start-backend.sh` (`FLASK_DB_*`) e o mesmo comando (`flask run`), com `FLASK_DB_HOST=db`.
- **Arquivos `.dockerignore` por imagem** (`Dockerfile.backend.dockerignore` e `Dockerfile.frontend.dockerignore`): cada imagem recebe só o que precisa.

## Estrutura do repositório

```
├── docker-compose.yml                  # orquestração
├── Dockerfile.backend                  # imagem do Flask (Python 3.12)
├── Dockerfile.frontend                 # build do React (Node 18) + NGINX
├── nginx/default.conf                  # proxy reverso + balanceamento
├── Dockerfile.*.dockerignore           # contexto de build de cada imagem
├── .env                                # versões, réplicas, porta e credenciais
└── (código original: run.py, guess/, repository/, frontend/, requirements.txt ...)
```

## Como instalar e rodar

Pré-requisitos: Docker 20.10+ com Docker Compose v2.

```bash
git clone https://github.com/angelicanieves/guess_game
cd <pasta>
docker compose up -d --build
docker compose ps        # aguarde os serviços ficarem "healthy"
```

Acesse **http://localhost:8080**, crie um jogo na tela *Creator*, guarde o `game_id` e tente adivinhar na tela *Breaker*.

Comandos úteis:

```bash
docker compose logs -f backend      # logs do backend
docker compose down                 # para tudo (mantém os dados)
docker compose down -v              # para tudo e APAGA o volume do banco
```

## Verificando o balanceamento

O NGINX devolve o cabeçalho `X-Upstream-Server` com o IP da réplica que atendeu:

```bash
for i in 1 2 3 4 5 6; do curl -s -o /dev/null -D - http://localhost:8080/api/ | grep -i x-upstream; done
```

Os IPs devem se alternar entre as réplicas (o endpoint pode responder 404; o que importa é o cabeçalho).

## Verificando a resiliência

```bash
# derruba uma réplica do backend: o jogo continua funcionando e ela volta sozinha
docker kill $(docker compose ps -q backend | head -1)
docker compose ps

# derruba o banco: ele reinicia e os dados continuam (volume pgdata)
docker kill $(docker compose ps -q db)
```

Para mudar o número de réplicas: ajuste `BACKEND_REPLICAS` no `.env` ou use
`docker compose up -d --scale backend=5`.

## Como atualizar os componentes

Todas as versões ficam no arquivo `.env`. Edite o valor e execute o comando indicado:

| Componente         | Variável                         | Atualização                                   |
|--------------------|----------------------------------|-----------------------------------------------|
| Postgres           | `POSTGRES_VERSION=16`            | `docker compose up -d db`                     |
| Python (backend)   | `PYTHON_VERSION=3.12`            | `docker compose up -d --build backend`        |
| Node (build front) | `NODE_VERSION=18.17.0`           | `docker compose up -d --build frontend`       |
| NGINX              | `NGINX_VERSION=1.27`             | `docker compose up -d --build frontend`       |
| Tag da imagem back | `BACKEND_VERSION=1.0.0`          | `docker compose up -d --build backend`        |
| Tag da imagem front| `FRONTEND_VERSION=1.0.0`         | `docker compose up -d --build frontend`       |

O Compose recria apenas o serviço cujo valor mudou; os demais continuam rodando.
Para voltar a uma versão anterior, basta restaurar o valor antigo.

> ⚠️ **Postgres:** trocar a versão *minor* (ex.: 16.3 → 16.6) é direto. Trocar de versão *major* (ex.: 16 → 17)
> exige migração dos dados (`pg_dump`/`pg_restore` ou `pg_upgrade`), pois o formato do diretório de dados muda.

## Observações

- As credenciais do `.env` são de demonstração; em produção use secrets/variáveis seguras.
- O `.env` é versionado de propósito, para o projeto funcionar logo após o `git clone`. O `docker-compose.yml` também traz valores padrão equivalentes.
