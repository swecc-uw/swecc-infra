# swecc-infra

Production Swarm configs, env secrets sync, and the **api.swecc.org** TLS gateway (`prod_nginx`).

## What runs where

| Concern | Repo | Deploy |
|--------|------|--------|
| App images (server, bench-api, …) | [swecc-core](https://github.com/swecc-uw/swecc-core) | `deploy-*.yml` on push to `main` |
| Docker configs (`server_env`, …) | **this repo** | `Sync Docker Configs` (schedule + push to `main`) |
| TLS + routing `api.swecc.org` | **this repo** | `Deploy Gateway` / `Deploy Nginx` |

The live gateway is **`prod_nginx`** (stack `prod`, `nginx.conf` in this repo). Config is copied to **`/etc/nginx/swecc-api.conf`** on the swarm manager (never bind-mount the GHA workspace path). It must stay on overlay **`prod_swecc-network`** with upstreams **`server:8000`**, **`bench-api:8000`**, **`sockets:8004`** (Swarm service names — not `swecc_stack_*`, which are optional aliases and break `nginx -t` when missing).

Reference SWAG snippets live in swecc-core [`infra/gateway/`](https://github.com/swecc-uw/swecc-core/tree/main/infra/gateway); mirror route changes into **both** repos’ nginx configs.

## Migrations vs API outages

**Bench schema migrations run in the `server` image** (`manage.py migrate` in swecc-core `s/ops/deploy.sh`). **Always deploy `server` before `bench-api`** (swecc-core `deploy-bench-api.yml` already does this).

- **swecc-core only** for app deploys: push to `main` on the relevant path, or run **Deploy Bench API** / **Deploy Server** manually.
- **swecc-infra only** when changing `nginx.conf`, `stack.yml`, or env configs — not for every migration.

If `api.swecc.org` is unreachable (connection refused on :443), run **Deploy Gateway** (`workflow_dispatch`) — do not redeploy bench-api until the gateway shows `1/1` and public `:443` checks pass in the job log. The deploy script also fails if **Route53/DNS** does not point at this host’s public IP, or if **AWS security group** blocks inbound TCP 80/443.

## Workflows

- **Deploy Gateway** — stack deploy, publish :80/:443, sync `nginx.conf`, roll only when config/ports change (one job at a time via concurrency).
- **Deploy Nginx** — manual `workflow_dispatch` only (do not duplicate push triggers).
- **Sync Docker Configs** — refresh Swarm configs; may trigger swecc-core / other service deploys when env changes.

### Bench RabbitMQ (optional dispatch)

`bench-api_env` / `bench-worker_env` include `BENCH_RABBIT_USER`, `BENCH_RABBIT_PASS`, and `ORCH_MQ_ENABLED=0` (MQ off until you intentionally enable it). Set repo secrets before the next sync:

```bash
gh secret set BENCH_RABBIT_USER --repo swecc-uw/swecc-infra --body-file /path/to/user.txt
gh secret set BENCH_RABBIT_PASS --repo swecc-uw/swecc-infra --body-file /path/to/pass.txt
```

After merge, run **Sync Docker Configs**, then on the swarm manager provision the Rabbit user: `s/ops/rabbitmq.sh bench-api` (from [swecc-core](https://github.com/swecc-uw/swecc-core)). Pairs with [swecc-core#62](https://github.com/swecc-uw/swecc-core/pull/62).

### Knowledge service

`knowledge_env` reuses the `DB_*` and `RABBIT_HOST` / `RABBIT_PORT` / `RABBIT_VHOST` secrets and adds four of its own. Set the login before the first sync; the knowledge deploy fails without it.

```bash
gh secret set KNOWLEDGE_RABBIT_USER --repo swecc-uw/swecc-infra --body-file /path/to/user.txt
gh secret set KNOWLEDGE_RABBIT_PASS --repo swecc-uw/swecc-infra --body-file /path/to/pass.txt
```

`KNOWLEDGE_CHANNEL_IDS` is a comma-separated list of Discord channel IDs to capture. While it is unset nothing is stored.

`KNOWLEDGE_API_KEY` is shared by the bot and the knowledge service, so it goes into both `bot_env` and `knowledge_env`. The bot sends it with `/ask`, backfill and moderation requests, and the service refuses requests without it. While it is unset the service refuses all of them and still captures messages.

```bash
openssl rand -hex 32 | gh secret set KNOWLEDGE_API_KEY --repo swecc-uw/swecc-infra
```

After setting or changing it, run **Sync Docker Configs**, then **Deploy Bot** in swecc-core. The sync redeploys the knowledge service by itself but not the bot. Pairs with [swecc-core#103](https://github.com/swecc-uw/swecc-core/pull/103).

A change to the config triggers **Deploy Knowledge** in swecc-core, which creates or updates the RabbitMQ login itself. Pairs with [swecc-core#100](https://github.com/swecc-uw/swecc-core/pull/100).
