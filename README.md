# Yandex Serverless Guestbook

Guestbook on Yandex Cloud serverless services:

- static frontend in a private Object Storage bucket, served through API Gateway;
- two Cloud Functions replicas (`guestbook-api-a`, `guestbook-api-b`) behind an API Gateway canary release at 50/50;
- messages stored in Serverless YDB (`guestbook-db`, table `messages`);
- PowerShell and Bash scripts drive all deployment steps through `yc` and add an alternative Serverless Containers path.

Live demo: <https://d5d1qh1cvaqu4m23j7ab.pzzsjmlr.apigw.yandexcloud.net/>

## Architecture

```text
browser
   |
   v
API Gateway (guestbook-gateway, HTTPS)
   |-- /, /app.js, /styles.css, /assets/fonts/*.woff2 --> Object Storage bucket (private, service account access)
   |-- /api/* --> Cloud Functions, canary 50%
                   |-- stable --> guestbook-api-a (replica-a)
                   `-- canary --> guestbook-api-b (replica-b)
                                    |
                                    v
                           Serverless YDB
                           database guestbook-db
                           table messages
```

Every JSON response includes `replica`, `backend_version` and `timestamp`. The UI shows the frontend version (`FRONTEND_VERSION` in `frontend/app.js`) and the last backend replica and version. The "Проверить распределение" button sends 12 health requests and prints which replica and version answered each one.

The interface uses neutral zinc surfaces, locally served Manrope fonts (`frontend/assets/fonts/`, SIL Open Font License 1.1), a dark default theme and a light theme switch stored in `localStorage`.

## API

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/api/health` | Health check with replica metadata |
| `GET` | `/api/replica` | Same as health check |
| `GET` | `/api/messages` | Latest 100 messages, newest first |
| `POST` | `/api/messages` | Create a message: `{"author": "...", "text": "..."}` |

Validation: `author` is required and limited to 80 characters, `text` is required and limited to 1000 characters.

## YDB schema

```sql
CREATE TABLE IF NOT EXISTS messages (
    id Utf8,
    author Utf8,
    text Utf8,
    created_at Timestamp,
    PRIMARY KEY (id)
);
```

## Prerequisites

- Yandex Cloud CLI (`yc`) configured for the target cloud and folder (`yc config list`).
- A service account `guestbook-sa` with folder roles: `ydb.editor`, `storage.viewer`, `serverless.functions.invoker`, `serverless.containers.invoker`, `container-registry.images.puller`.
- A private Object Storage bucket. Default: `guestbook-frontend-b1g3s2vskfgfocba7pcd`.
- Python 3 for schema initialization and packaging. The YDB script installs `ydb==3.40.1` into `.tools/pydeps` on first run.
- Docker only for the Serverless Containers path.

All scripts accept parameters through environment variables, so names can be changed without editing files. Defaults match the live deployment:

| Variable | Default |
| --- | --- |
| `FUNCTION_A`, `FUNCTION_B` | `guestbook-api-a`, `guestbook-api-b` |
| `BACKEND_VERSION_A`, `BACKEND_VERSION_B` | `1.0.0`, `1.0.1` |
| `YDB_DATABASE_NAME` | `guestbook-db` |
| `SERVICE_ACCOUNT_NAME` | `guestbook-sa` |
| `BUCKET_NAME` | `guestbook-frontend-b1g3s2vskfgfocba7pcd` |
| `GATEWAY_NAME`, `CANARY_WEIGHT` | `guestbook-gateway`, `50` |
| `REGISTRY_NAME`, `CONTAINER_A`, `CONTAINER_B` | `guestbook-registry`, `guestbook-api-a`, `guestbook-api-b` |

## Deploy

Run from the repository root. PowerShell 5.1+ and Bash versions do the same work.

```powershell
./scripts/init-ydb.ps1
./scripts/update-functions.ps1
./scripts/update-frontend.ps1
./scripts/deploy-gateway.ps1
```

```bash
./scripts/init-ydb.sh
./scripts/update-functions.sh
./scripts/update-frontend.sh
./scripts/deploy-gateway.sh
```

What each script does:

1. `init-ydb` resolves the YDB endpoint and database from `yc ydb database get`, gets an IAM token, runs `scripts/init_ydb.py` to create the `messages` table and prints the row count.
2. `update-functions` zips `backend/app.py` and `backend/requirements.txt`, creates/updates both functions with `python312`, entrypoint `app.handler`, 256 MB memory, 15 s timeout, and per-replica `REPLICA_ID` / `BACKEND_VERSION` environment variables.
3. `update-frontend` uploads `index.html`, `app.js`, `styles.css` and the three Manrope WOFF2 files to the bucket with explicit content types. The bucket remains private.
4. `deploy-gateway` renders `infra/api-gateway.yaml.template` into `build/api-gateway.yaml`, creates or updates the API Gateway and sets the canary weight and `function_id` canary variable to replica B.

### Serverless Containers alternative

The same backend can run in Serverless Containers instead of Cloud Functions.

```powershell
./scripts/update-containers.ps1
```

```bash
./scripts/update-containers.sh
```

The script builds `backend/Dockerfile` (`python:3.12-slim`), pushes `guestbook-api:latest` to Container Registry, and deploys a revision for each of the two containers with different `REPLICA_ID` and `BACKEND_VERSION`. The build uses `--provenance=false --sbom=false` because Container Registry rejects Docker attestation manifests. Set `NETWORK_ID` if the containers need a specific VPC network. Serverless Containers are not part of the live demo path; the API Gateway routes to Cloud Functions.

## Configuration notes

- API Gateway uses `x-yc-apigateway.variables.function_id` with default replica A and a canary variable pointing to replica B. The canary branch is marked with the `x-yc-apigateway-release: canary` response header.
- The YDB endpoint returned by `yc ydb database get` contains the database path (`grpcs://host:2135/?database=/ru-central1/...`), so all scripts split it into `YDB_ENDPOINT` and `YDB_DATABASE`.
- The backend authenticates to YDB with `ydb.iam.MetadataUrlCredentials()` and needs `requests` in the container image.
- `scripts/update-containers.ps1` and `.sh` create the registry and containers when they do not exist.

## Project layout

```text
backend/            API handler, HTTP wrapper and Dockerfile
frontend/           static UI (HTML, CSS, JS and local Manrope fonts)
infra/              API Gateway OpenAPI template
scripts/            YDB schema, functions, frontend, gateway and containers scripts
```

## Verification

```bash
URL=https://d5d1qh1cvaqu4m23j7ab.pzzsjmlr.apigw.yandexcloud.net

curl -s "$URL/api/health"
curl -s "$URL/api/messages"

curl -s -X POST "$URL/api/messages" \
  -H 'Content-Type: application/json' \
  -d '{"author":"Иван","text":"Проверка"}'
```
