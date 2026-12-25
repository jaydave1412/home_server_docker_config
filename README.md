# Home server Docker configuration

This repository runs the home-server services with Docker Compose. The current
container inventory is below. The later sections document the shared Postgres,
n8n, Redis queue, WAHA, and S3 backup setup in detail.

## Current containers

| Service | Container | Role | Host ports | Persistent data |
| --- | --- | --- | --- | --- |
| `arcane` | `arcane` | Docker web manager | `3552` | `arcane_data`; the repo is mounted at `/opt/docker` |
| `jellyfin` | `jellyfin` | Media server | `8096`, `8920`, `7359/udp`, `1900/udp` | `media/library` (config), `media/tvshows`, `media/movies` |
| `sonarr` | `sonarr` | TV library manager | `8989` | `sonarr/config`, `media/tvshows`, `media/downloads` |
| `radarr` | `radarr` | Movie library manager | `7878` | `radarr/config`, `media/movies`, `media/downloads` |
| `flaresolverr` | `flaresolverr` | Browser proxy for indexer apps | `8191` | None |
| `prowlarr` | `prowlarr` | Indexer manager | `9696` | `prowlarr/config` |
| `qbittorrent` | `qbittorrent` | Torrent client | `8080`, `6881/tcp`, `6881/udp` | `qbittorrent/config`, `media/downloads` |
| `uptime-kuma` | `uptime-kuma` | Uptime monitoring | `3001` | `uptime-kuma/data` |
| `postgres` | `home_server_docker_config-postgres-1` | Shared Postgres 18 on Immich's image | None | Named volume `postgres_data` |
| `postgres-provision` | `home_server_docker_config-postgres-provision-1` | One-shot role/database setup; exits 0 | None | None |
| `n8n-redis` | `home_server_docker_config-n8n-redis-1` | n8n execution queue (AOF enabled) | None | Named volume `n8n_redis_data` |
| `n8n` | `home_server_docker_config-n8n-1` | n8n editor, API, and webhook main process | `5678` | Named volume `n8n_data` |
| `n8n-worker` | `home_server_docker_config-n8n-worker-1` | Executes queued n8n workflows | None | Shares `n8n_data` |
| `waha` | `waha` | WhatsApp HTTP API for n8n, using the GOWS engine | `127.0.0.1:3000` | Named volume `waha_media`; session databases in shared Postgres |
| `postgres-backup` | `home_server_docker_config-postgres-backup-1` | Scheduled Postgres dump/checksum/S3 upload | None | Generated targets manifest (read-only), temp volume `postgres_backup_tmp` |
| `pgadmin` | `pgadmin` | pgAdmin web UI for the shared Postgres | `127.0.0.1:5050` | Named volume `pgadmin_data` |

The long project-prefixed container names are Compose's defaults for this project
directory; they change if the project is started under a different name.

Data flow:

```text
browser -> n8n:5678 -> Postgres
                    \-> Redis -> n8n-worker -> Postgres
browser -> pgAdmin (127.0.0.1:5050) -> Postgres
browser -> SSH tunnel -> WAHA dashboard (127.0.0.1:3000) -> WAHA
n8n / n8n-worker -> WAHA API (waha:3000)
WAHA -> n8n webhook (n8n:5678)
WAHA -> Postgres (waha_* session databases)
postgres-backup -> Postgres (read-only role)
postgres-backup -> Terraform-managed S3 backup buckets
```

Postgres and Redis are only on the internal `n8n_backend` network. n8n, the
worker, WAHA, and the backup job also attach to the default network for
outbound internet access and service-to-service traffic. WAHA also attaches to
`n8n_backend` to reach Postgres. pgAdmin's published port is loopback-only,
`127.0.0.1:5050`, and WAHA's dashboard/API is loopback-only on
`127.0.0.1:3000`; n8n's `5678` is the only new database-stack port reachable
from the LAN.

### Pinned images

These versions were checked on 2026-12-25:

| Component | Image |
| --- | --- |
| Postgres | `ghcr.io/immich-app/postgres:18-vectorchord1.5.0@sha256:144a8b17a1ad69b10086b64d5a5a76d360faf40d371f1d9818089329dfa9a122` |
| n8n | `docker.io/n8nio/n8n:3.7.6@sha256:159f0a34add1ebc16dfc788997f2c2d7efafc505527ce735564245520df7d7b4` |
| Redis | `redis:8.12.2-alpine@sha256:7c001f908c1ff6b7cb87fabf75dce17abea4de0f4a4a1e26d94a43a7c2a4ddb2` |
| pgAdmin | `dpage/pgadmin4:9.20.0@sha256:be5b963a2c81bef2aef121e88d0258842b9594f096d83eb95ab6b11f071e1077` |
| WAHA | `devlikeapro/waha:latest-2026.11.1@sha256:10269d02a020472ca6ed6d58a3a7c3a67cae6a551bb45ebdfe3492077121feaf` |

WAHA was previously distributed as Core and Plus. Since 2026.6.1 all features
are in the free `devlikeapro/waha` image. The pinned tag is amd64; on an arm64
host use the matching `arm-2026.11.1` image/tag and update the digest.

The Postgres image is Immich's image rather than the stock Postgres image. It
includes VectorChord, pgvector, and the tuning Immich expects. We pin Postgres
18 because n8n 3.7.6 currently supports Postgres 17 and 18; Immich supports
18, but its current default installation uses 19. Recheck both projects'
supported versions before changing the database major. The backup image is
built from the exact same Postgres digest declared by the
`x-postgres-image` anchor in `docker-compose.yml`, so its `pg_dump` and
`pg_restore` versions match the server.

Only one place defines the Postgres digest. The backup image's `Dockerfile`
receives it from Compose as `POSTGRES_IMAGE`.

## Layout

```text
docker-compose.yml                         service definitions
.env.example                               environment variable template
infra/postgres/provision.sh                roles/database setup (n8n, WAHA, backup), once per start
infra/postgres-backup/Dockerfile           Postgres + AWS CLI + scheduler
infra/postgres-backup/postgres-backup.sh   dump/validate/upload logic
infra/postgres-backup/crontab              02:00 and 14:00 Asia/Kolkata
infra/postgres-backup/generated/targets.json  generated by Terraform; commit after apply
infra/terraform/                           backup and WAHA media buckets, IAM, retention, manifest
```

The generated `targets.json` contains bucket names, regions, prefixes, and
database selectors. It contains no credentials. It is generated by Terraform
and must not be edited by hand. The directory exists before the first apply
with only a `.gitkeep`; the backup job cannot run successfully until Terraform
has written the manifest and you have deployed it.

## Prerequisites

- Docker Engine with Compose v2.
- Terraform **1.10 or newer** (required for S3 native state locking).
- AWS CLI v2 configured with an administrative profile named `softwave` (or
  change the name consistently in the commands below). Keep that profile for
  AWS CLI bootstrap and Terraform only; it is never put in `.env`.
- A shell with `openssl` (or another way to generate random hex passwords).

The examples use placeholder values such as `<STATE_BUCKET>` and the profile
`softwave`. Commands are shown in Bash syntax; adapt quoting for PowerShell.

## AWS CLI profile

The examples use the profile name `softwave` for bootstrap commands and
Terraform. Create/confirm it first:

```bash
aws configure --profile softwave
# Or, if the profile uses IAM Identity Center:
aws sso login --profile softwave
aws sts get-caller-identity --profile softwave
```

The profile needs permission to create/configure the S3 state, backup, and WAHA
media buckets; manage the Terraform workload IAM users and their access keys;
and call `access-analyzer:ValidatePolicy`. It also needs `iam:UpdateUser` when
changing `iam_user_path`. It is the administrative profile; it must not be the
restricted backup key stored in `.env`.

Terraform does not accept `--profile`. Give it the profile through the
environment variable:

```bash
export AWS_PROFILE=softwave
# PowerShell: $env:AWS_PROFILE = "softwave"
```

The AWS CLI accepts both this environment variable and the explicit
`--profile softwave` used in the commands below. If the AWS CLI works but
Terraform reports `InvalidClientTokenId`, Terraform is using a different profile
or expired credentials; verify with `aws sts get-caller-identity --profile softwave`.

## 1. Create the Terraform state bucket with the AWS CLI

The state bucket is deliberately bootstrapped outside Terraform. Terraform
cannot create the bucket that stores its own state. This bucket is **not** a
backup destination and is never listed in Terraform's target configuration.

Choose a globally unique `<STATE_BUCKET>` and `<AWS_REGION>`, then create it:

```bash
# In us-east-1:
aws s3api create-bucket --bucket <STATE_BUCKET> --region <AWS_REGION> \
  --profile softwave

# In any other region, use the location constraint instead:
aws s3api create-bucket --bucket <STATE_BUCKET> --region <AWS_REGION> \
  --create-bucket-configuration LocationConstraint=<AWS_REGION> \
  --profile softwave
```

Protect the state bucket:

```bash
aws s3api put-bucket-versioning \
  --bucket <STATE_BUCKET> \
  --versioning-configuration Status=Enabled \
  --profile softwave

aws s3api put-bucket-encryption \
  --bucket <STATE_BUCKET> \
  --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}' \
  --profile softwave

aws s3api put-public-access-block \
  --bucket <STATE_BUCKET> \
  --public-access-block-configuration \
  'BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true' \
  --profile softwave
```

Do not add lifecycle expiration to this bucket. Leave it outside Terraform and
out of `backup_targets`. It should only be reachable with your AWS
administrative credentials.

## 2. Create the backup buckets and manifest with Terraform

Backup buckets are **created and managed by Terraform**. The AWS CLI does not
create them. Terraform creates:

- one S3 bucket per entry in `backup_targets`, with public access blocked,
  TLS-only bucket access, default SSE-S3 encryption, versioning, and lifecycle
  retention;
- the backup IAM user and a policy that can only upload under the configured
  bucket/prefix combinations;
- `infra/postgres-backup/generated/targets.json`, the target manifest used by
  the backup script.

Prepare local configuration:

```bash
cd infra/terraform
cp backend.hcl.example backend.hcl
cp terraform.tfvars.example terraform.tfvars
```

Edit `backend.hcl` with `<STATE_BUCKET>` and the state bucket's region (the
example key is `postgres-backup/terraform.tfstate`). Edit
`terraform.tfvars` with:

- the AWS region for the backup buckets, which is also written into the
  manifest;
- a globally unique bucket name for each target;
- the target's prefix, retention, and database selectors.
- the IAM path for workload users (`iam_user_path`, default `/home-server/`).

Do not use the state bucket name as a backup target. `backend.hcl` and
`terraform.tfvars` are local, ignored files. The Terraform command needs
permissions to create/configure S3 buckets and IAM users/policies, so run it
with the administrative AWS profile, not with the restricted backup key.

```bash
export AWS_PROFILE=softwave
terraform init -backend-config=backend.hcl
terraform plan
terraform apply
```

The first apply creates the target buckets and the IAM user. It does not create
an access key. The apply writes the generated manifest and prints outputs such
as the backup bucket names and IAM user name. The manifest is not secret:
commit it and deploy it to the Compose checkout on the Docker host:

```bash
git add infra/postgres-backup/generated/targets.json
git commit -m "Update Postgres backup targets"
```

If Terraform runs on a workstation while Compose runs on the server, pull that
commit on the server. The backup container mounts the manifest directory, so a
new manifest is picked up by the next run; no image rebuild or container
restart is needed. Keeping the manifest in the deploy checkout also means the
Docker host does not need Terraform or AWS administrative credentials.

Terraform state lives in the CLI-created bucket with native S3 locking. Keep
the committed provider lock file. Do not commit `.terraform`, state, plans, or
local `*.tfvars` files.

## 3. Create the restricted upload access key

Terraform creates the backup IAM user but deliberately does not create its
access key, so the secret never lives in Terraform state. Using the same
administrative AWS CLI profile:

```bash
aws iam create-access-key --user-name postgres-backup --profile softwave
```

Use the user name from `terraform output backup_iam_user_name` if you changed
it. Put the returned access key ID in `BACKUP_AWS_ACCESS_KEY_ID` and the secret
access key in `BACKUP_AWS_SECRET_ACCESS_KEY` in the deployment host's `.env`.
The terminal displays the secret; do not paste it into chat, a commit, or a
support ticket.

This identity may upload under the configured backup prefixes and list its
multipart-upload state. It cannot list, read, or delete backups, and it has no
access to the Terraform state bucket. When you add another target later,
Terraform extends this same policy automatically; the key itself does not
change.

All Terraform-managed workload IAM users, including `postgres-backup` and
`waha-media-uploader`, are placed under the `/home-server/` path. The user
names remain unchanged. Moving an IAM user to a different path changes its ARN
but preserves the user, its attached policies, and its access-key credentials,
so the existing `.env` access key does not need to be replaced. Policies that
refer to these users as resources must use the new ARN form,
`arn:aws:iam::<ACCOUNT_ID>:user/home-server/<user-name>`. The administrative
identity needs `iam:UpdateUser` during the migration and can use
`arn:aws:iam::<ACCOUNT_ID>:user/home-server/*` as the wildcard afterward; old
root-level ARNs can be removed from its management policy once the Terraform
path update has been applied.

## WAHA media bucket and uploader

The same Terraform root also creates a separate S3 destination for WhatsApp
media archived by n8n. It is not a Postgres backup target and is not written
into `targets.json`. Set its globally unique name in `terraform.tfvars`:

```hcl
waha_media_bucket = "home-server-jay-waha-media"
```

`waha_media_prefix` defaults to `waha-media` and
`waha_media_iam_user_name` defaults to `waha-media-uploader`.

Terraform creates:

- a bucket with public access blocked, bucket-owner-enforced ownership (ACLs
  disabled), default SSE-S3 encryption, a TLS-only bucket policy, and
  versioning; noncurrent versions expire after 30 days, incomplete multipart
  uploads abort after one day, and current-version media does not expire;
- a dedicated IAM user with an inline policy allowing only
  `s3:GetBucketLocation` on the bucket and `s3:PutObject`,
  `s3:ListMultipartUploadParts`, and `s3:AbortMultipartUpload` under the
  configured prefix. The user is created under the same `/home-server/` IAM
  path as the backup user.

The AWS S3 node in n8n calls `s3:GetBucketLocation` before uploading and may
use multipart uploads, which is why those permissions are included. The user
cannot list, read, or delete objects.

Terraform deliberately does not create the uploader's access key. After
applying, create one with the administrative profile:

```bash
aws iam create-access-key --user-name waha-media-uploader --profile softwave
```

Store the key in n8n's AWS (IAM) credential with region `ap-south-1`. Do not
put these keys in `.env` or commit them. Terraform outputs
`waha_media_bucket`, `waha_media_prefix`, and
`waha_media_iam_user_name` for configuration. The n8n workflow that downloads
selected WhatsApp media and uploads it to this bucket is maintained in n8n,
not in this repository. The bucket is private and separate from the Postgres
backup buckets.

Validate the generated IAM identity policy and bucket policy with IAM Access
Analyzer before applying. The administrative identity running Terraform needs
permission to create and manage the bucket and IAM user and to call
`access-analyzer:ValidatePolicy`. S3 Standard storage and request charges apply
to this bucket; see the [S3 pricing page](https://aws.amazon.com/s3/pricing/).

## 4. Configure environment variables

`.env` is ignored and must never be committed. If it already exists (for
example with `ARCANE_ENCRYPTION_KEY`), merge the new block from `.env.example`
into it rather than replacing the file.

Generate secrets with:

```bash
openssl rand -hex 24   # database/Redis passwords, one per value
openssl rand -hex 32   # N8N_ENCRYPTION_KEY, WAHA_API_KEY, WAHA_DASHBOARD_PASSWORD
```

Use only the hex output for these values. That avoids special characters that
would require shell- or Compose-specific escaping. The values are:

- `POSTGRES_SUPERUSER` / `POSTGRES_SUPERUSER_PASSWORD`: administrator for the
  shared cluster. Keep both stable after the first initialization. The database
  image's initial role and password are set from these values; changing them
  later requires changing the role in Postgres as well.
- `N8N_DB_NAME` / `N8N_DB_USER` / `N8N_DB_PASSWORD`: n8n's own database and
  role. The provisioning service creates them and keeps the role password in
  sync with this file. Treat the database and role names as fixed after first
  initialization: renaming them creates a new, empty role/database rather than
  migrating the existing one. Password changes are synchronized on the next
  provisioning run.
- `POSTGRES_BACKUP_USER` / `POSTGRES_BACKUP_PASSWORD`: read-only backup role.
  It is a member of `pg_read_all_data` and has `BYPASSRLS` so row-level security
  cannot silently omit rows from a dump; it is not a superuser and cannot modify
  data.
- `N8N_REDIS_PASSWORD`: queue authentication.
- `N8N_ENCRYPTION_KEY`: n8n's credential encryption key. It is not included in
  Postgres dumps. Save a copy in a password manager now. If it is lost,
  credentials restored from a dump cannot be decrypted.
- `N8N_LICENSE_ACTIVATION_KEY`: optional n8n license activation key for paid
  features. Never commit the real key. If the instance already has an activated
  license—including an automatically issued Community license—the environment
  variable is ignored; change or enter the license in n8n under **Instance
  settings → Plan & usage**. The instance needs outbound access to n8n's
  license server for activation and renewal.
- `N8N_HOST`, `N8N_PROTOCOL`, `N8N_WEBHOOK_URL`, `N8N_SECURE_COOKIE`: the
  externally visible address n8n should generate. For direct LAN HTTP, use the
  server's IP and port, `http`, and `false` for the secure cookie. If you put
  n8n behind an HTTPS reverse proxy, use the public HTTPS URL and `true`.
- `PGADMIN_DEFAULT_EMAIL` / `PGADMIN_DEFAULT_PASSWORD`: login for the pgAdmin
  web UI, not a database account. pgAdmin is published only on
  `127.0.0.1:5050`. The password must be set before starting `pgadmin`; it is
  written into a fresh `pgadmin_data` volume on first start, so later changes
  must be made in pgAdmin.
- `WAHA_DB_USER` / `WAHA_DB_PASSWORD`: WAHA's own Postgres role and password,
  separate from the n8n and backup roles. The provisioning service creates the
  role with `CREATEDB` and keeps its password in sync, because WAHA creates and
  drops one database per WhatsApp session. Treat the role name as fixed after
  first initialization. WAHA creates its databases on first use; they are not
  created by the provisioning script.
- `WAHA_API_KEY`: the key n8n and other API clients send in the `X-Api-Key`
  header. The WAHA dashboard asks for this key after login. Save a copy in a
  password manager.
- `WAHA_DASHBOARD_USERNAME` / `WAHA_DASHBOARD_PASSWORD`: login for the WAHA
  dashboard. These are web UI credentials, not the API key. The dashboard and
  API are published only on `127.0.0.1:3000` by default.
- `WAHA_BIND_ADDRESS` / `WAHA_PUBLIC_URL`: the host address WAHA binds to and
  the browser-facing URL used in WAHA links. The defaults are loopback-only, so
  use an SSH tunnel as described below. If you change the bind address to a LAN
  address, update the public URL to match.
- `BACKUP_AWS_ACCESS_KEY_ID` / `BACKUP_AWS_SECRET_ACCESS_KEY`: the restricted
  key created above. Do not put the administrative AWS CLI key here.

These values are passed only to the services that need them:
`postgres` gets the administrator login; n8n gets its own database login, the
Redis password, and the optional license key; `postgres-backup` gets the
read-only database login and the restricted AWS key; `pgadmin` gets only its
own web UI login and no database credentials; WAHA gets only its own database
login and its API/dashboard credentials. Neither n8n nor the worker receives
AWS credentials or the Postgres administrator login.

## 5. Start and check the new database services

Start the database and n8n services without restarting the existing media
services:

```bash
docker compose up -d postgres n8n-redis n8n n8n-worker postgres-backup pgadmin
```

Compose also starts the one-shot `postgres-provision` service because it is a
dependency. A successful provision exits with status 0; it is expected to
appear as exited in `docker compose ps -a`. The provisioning script creates the
n8n database/role, the WAHA role, and the backup role if they are missing, and
resets the managed role passwords to match `.env`. It never gives an
application role superuser privileges.

Check health and startup:

```bash
docker compose ps -a
docker compose logs -f postgres-provision n8n n8n-worker postgres-backup
```

Open `http://<N8N_HOST>:5678` (using the hostname/address from `.env`) and
create the n8n owner account. To confirm the worker path, run a simple workflow
and verify its execution completes while `n8n-worker` is running; the main
process enqueues work, and workers execute it.

### Test the backup path before waiting for the schedule

The schedule is `0 2,14 * * *` in `infra/postgres-backup/crontab`, interpreted
in `Asia/Kolkata`. Run the same script manually:

```bash
docker compose exec postgres-backup /usr/local/bin/postgres-backup
```

A second invocation while one is still running exits because the script holds
an exclusive lock. Check the container logs and S3 with the administrative AWS
CLI profile (the runtime key intentionally cannot list the bucket):

```bash
AWS_PROFILE=softwave terraform -chdir=infra/terraform output backup_buckets
aws s3 ls s3://<BUCKET>/postgres/ --recursive --profile softwave
```

If the manifest is missing or invalid, or if any explicit database include (even
one alongside `"*"`) names a database that does not exist, the run stops before
uploading. Once a run starts, a failure for one database or target does not stop
the others, but the run exits nonzero if any operation failed.

## WhatsApp with WAHA

WAHA runs as the `waha` service with the GOWS engine. Its configuration and
session/auth state live in the shared Postgres. With `WAHA_NAMESPACE=all`, WAHA
creates `waha_all` plus one database per session, such as `waha_gows_default`.
That is why the dedicated role needs `CREATEDB`. Received media is kept for
seven days in the local `waha_media` volume and is not stored in Postgres.

Start it (Compose also starts Postgres and its provisioning dependency if they
are not already running):

```bash
docker compose up -d waha
docker compose logs -f waha
```

The dashboard and API are bound to `127.0.0.1:3000` by default. On the Docker
host, or through SSH port forwarding, open:

```bash
ssh -L 3000:127.0.0.1:3000 <user>@<docker-host>
```

Then open `http://127.0.0.1:3000/dashboard`. Log in with
`WAHA_DASHBOARD_USERNAME` / `WAHA_DASHBOARD_PASSWORD`, then enter
`WAHA_API_KEY` when the dashboard asks for the API key. Create or start the
default session and scan its QR code with the phone under **WhatsApp → Linked
Devices**. Do not expose port 3000 to the internet; the credentials protect the
API and dashboard, but this setup has no TLS reverse proxy.

### Connect n8n

1. In n8n, install the community node `@devlikeapro/n8n-nodes-waha`.
2. Create WAHA API credentials with Base URL `http://waha:3000` and the API key
   from `.env`.
3. Add a WAHA Trigger to a workflow. n8n shows a webhook URL such as
   `http://homelab:5678/webhook/<path>`. Configure the matching session webhook
   in WAHA with the same path but the internal Compose host:
   `http://n8n:5678/webhook/<path>` (use the `webhook-test` path when testing).
4. Select the needed events (for example `message`, `message.any`, and
   `session.status`), activate the workflow, and test an incoming message end to
   end.

Always use `http://waha:3000` from n8n and the worker, not the loopback
dashboard address. `WAHA_BASE_URL=http://waha:3000` also makes media URLs in
webhook events internal, so workflows should download and forward media through
n8n rather than exposing those URLs to end users. A webhook URL must resolve
from inside the WAHA container; the Compose service name `n8n` always does,
while the externally visible `homelab` name may not.

## Backup format, schedule, and retention

The runner uploads custom-format `pg_dump` files. With the default target:

```text
s3://<BUCKET>/postgres/<encoded-database>/<YYYY>/<MM>/<DD>/<encoded-database>-<UTC timestamp>Z.dump
s3://<BUCKET>/postgres/<encoded-database>/<YYYY>/<MM>/<DD>/<encoded-database>-<UTC timestamp>Z.dump.sha256
```

Database names are URL-encoded in object keys. Ordinary names such as `n8n` are
unchanged. The checksum file uses the dump file's basename, so download both
files and run `sha256sum -c` on the downloaded `.sha256` file.

Every run:

1. Reads and validates a snapshot of the generated manifest, then lists all
   connectable, non-template databases. The default `["*"]` selector includes
   databases added later.
2. Dumps one database at a time with the read-only backup role, validates the
   archive with `pg_restore --list`, and calculates its SHA-256. It never
   uploads a dump that failed this validation.
3. Uploads the validated dump and checksum to every target that selected that
   database, reusing the dump when there is more than one destination.
4. Continues after a failure for one database or target and exits nonzero if
   any operation failed. Temporary files are removed on success or failure.

There is no local retention: S3 lifecycle manages it. With the defaults in
`terraform.tfvars.example`, objects expire after 30 days, noncurrent versions
after 7 days, and incomplete multipart uploads after 1 day. These values are per
target and can be changed in Terraform. The lifecycle rule is scoped to the
target's prefix. Terraform-managed buckets have versioning and default SSE-S3
encryption.

There is no catch-up run when the host is offline at 02:00 or 14:00; the next
scheduled or manual run is the recovery point. There is no built-in alerting;
the container logs are the signal. A failed upload leaves a nonzero job status
but may leave a dump uploaded to another healthy target, which is why the job
continues per target/database.

### What is and is not backed up

Backed up:

- every selected Postgres database, including schema, data, and object
  permissions, in custom format;
- n8n workflow, credential, execution, and binary data, because n8n stores
  binary data in its database (`N8N_DEFAULT_BINARY_DATA_MODE=database`);
- WAHA configuration and session/auth databases (`waha_all`,
  `waha_gows_<session>`, and any other `waha_*` databases WAHA creates), because
  WAHA stores this state in Postgres.

Not backed up:

- **Redis**: it is a queue, not a cache or source of truth. Redis AOF is enabled
  so ordinary restarts keep queued work, but the Redis volume is not uploaded
  to S3. Losing Redis (or restoring Postgres while Redis still holds state) can
  lose or strand queued/in-flight executions; those executions may need to be
  rerun. Completed workflow definitions and execution history are in Postgres.
- **The n8n encryption key**: it is in `.env`, not in a database dump. Store it
  safely outside this repository.
- **The n8n data volume**: installed community-node packages and other local
  files are not in the database dump. Reinstall community nodes after a
  fresh-volume recovery.
- **WAHA media and environment secrets**: the Postgres backup job does not
  upload received media; it stays in the local `waha_media` volume for seven
  days. The Terraform root provides a separate WAHA media bucket for the n8n
  archive workflow, but that workflow is maintained in n8n, not here.
  `WAHA_API_KEY`, `WAHA_DASHBOARD_PASSWORD`, and the WAHA database password are
  in `.env`, not in a database dump.
- **Postgres roles and databases as definitions**: `pg_dump` does not dump
  roles or create databases. The provision service recreates the n8n, WAHA, and
  backup roles on initialization. WAHA creates its own databases on first use,
  so a restore must recreate each dumped `waha_*` database; future application
  roles and databases must be recreated from their own deployment code or SQL.
- **Immich media files and any other non-database data**: this job only covers
  Postgres.

These are logical dumps taken twice daily, not physical backups. There is no
point-in-time recovery or WAL archiving. The maximum typical loss on the
configured schedule is up to 12 hours.

## Shared Postgres for other applications

`postgres` is a shared cluster, not an n8n-only database. Its only published
network is the internal `n8n_backend` network. Attach future Compose services
that need it to that network. There is intentionally no host port; exposing
Postgres to the LAN would require a deliberate security/network change.

WAHA is already integrated with this cluster. It uses its own role,
`WAHA_DB_USER`, which the provision service gives `CREATEDB` because WAHA
creates and drops one database per session. WAHA creates and owns its `waha_*`
databases; the provision service does not create them. The default wildcard
backup selector includes those databases on the next backup run, and the
backup role can read them through `pg_read_all_data` and the default `PUBLIC`
connect privilege.

For a new application, create a separate role, database, and least-privilege
credentials. For example, from the running Postgres container:

```bash
docker compose exec postgres sh -c 'psql --username "$POSTGRES_USER" --dbname postgres'
```

```sql
CREATE ROLE myapp LOGIN PASSWORD '<strong-password>';
CREATE DATABASE myapp OWNER myapp;
GRANT CONNECT ON DATABASE myapp TO postgres_backup;
```

The backup role is a member of `pg_read_all_data` and has `BYPASSRLS`, so it can
read tables and sequences created later in a database it can connect to, even
if row-level security is enabled. If a new database revokes the default
`PUBLIC` connect privilege, grant `CONNECT` to `postgres_backup` explicitly.
Keep the role, database, and grants in the application's checked-in deployment
SQL or migrations so they can be recreated during recovery. Once the database
exists, the default wildcard selector includes it on the next backup run. No
backup-job code or image change is needed. If that target uses explicit database
names instead of `["*"]`, add the name to its Terraform selector and redeploy
the generated manifest.

The administrative Postgres credentials are for maintenance/provisioning only.
Give applications their own roles. Do not give n8n, Immich, or other apps the
administrator login.

## View the database with pgAdmin

pgAdmin runs at `http://localhost:5050` on the Docker host. Its published port
is bound to `127.0.0.1`, so the UI is not reachable from the LAN. The Postgres
service itself remains unpublished; pgAdmin reaches it as host `postgres` over
the internal `n8n_backend` network.

1. Set `PGADMIN_DEFAULT_PASSWORD` in `.env` to a strong password for the
   pgAdmin login. This is the web UI account, not a database account. It is
   applied only when a fresh `pgadmin_data` volume is created; later changes
   must be made in pgAdmin's UI.
2. Start the service:

   ```bash
   docker compose up -d pgadmin
   ```

3. On the Docker host, open `http://localhost:5050` and log in with
   `PGADMIN_DEFAULT_EMAIL` and `PGADMIN_DEFAULT_PASSWORD` from `.env`.
4. From another computer, forward the loopback port over SSH and then use the
   same localhost URL:

   ```bash
   ssh -L 5050:127.0.0.1:5050 <user>@<docker-host>
   ```

5. Register the server (Servers -> Register -> Server):
   - Host: `postgres`
   - Port: `5432`
   - Maintenance database: `postgres`
   - Username: `postgres_admin` (the value of `POSTGRES_SUPERUSER` in `.env`)
   - Password: `POSTGRES_SUPERUSER_PASSWORD` in `.env`

   Use `postgres_backup` for read-only access to every database, or `n8n` for
   the n8n database owner. The administrative credentials are for maintenance
   only, as noted above.

## Future Immich use

This repository does not deploy Immich yet. The shared cluster uses Immich's
Postgres image so the required extensions are available when it is added.

- Give Immich its own database and application role. It should reach Postgres
  by the Compose service name `postgres` on the internal network.
- Immich's documented default expects a superuser database role. Its
  pre-existing-Postgres instructions include a no-superuser setup. Use that
  setup instead of making the Immich role a cluster superuser: create the
  database/role, then, as administrator, create the required extensions
  (`vchord` and `earthdistance` for the current Immich release), grant what
  Immich needs, and connect it with a `DB_URL` such as
  `postgresql://immich:<password>@postgres:5432/immich`.
- Verify the current extension/PostgreSQL requirements before onboarding
  Immich. Immich 4.x requires VectorChord 0.4 or newer and supports Postgres
  14-19; Postgres 18 with the pinned VectorChord 1.5 image is supported. n8n
  3.7.6 currently supports Postgres 17/18, so Postgres 19 is not used by this
  cluster yet.
- Once Immich's database is created, it is included by the wildcard backup
  selector. Its media library is separate and is not backed up by this job.
- Extension libraries are part of the database image, not the dump. Restoring
  an extension-bearing database requires the matching Immich Postgres image
  (and the extension available); extension creation may require the cluster
  administrator.
- A Postgres major upgrade affects every database in the shared cluster. Take
  and verify a backup first, follow Immich's major-version migration
  instructions, and test n8n and other databases before cutting over. Update
  the digest in the Compose anchor and rebuild `postgres-backup` from the same
  image. Do not point the running data directory at a different major image
  directly.

References: [Immich Docker Compose](https://docs.immich.app/install/docker-compose/),
[Immich with pre-existing Postgres](https://docs.immich.app/administration/postgres-standalone/),
and [n8n's supported Postgres versions](https://docs.n8n.io/deploy/host-n8n/configure-n8n/choose-n8ns-database/).

## Add or change backup buckets

Add another entry to `backup_targets` in `terraform.tfvars`, for example a
`secondary` target with its own globally unique bucket and prefix. All targets
are in `aws_region`; a bucket in another region needs a separate Terraform
root/provider configuration.

```hcl
# Add inside the existing backup_targets = { ... } map.
secondary = {
  bucket                            = "another-globally-unique-bucket"
  prefix                            = "postgres-archive"
  retention_days                    = 90
  noncurrent_version_retention_days = 14
  include_databases                 = ["n8n"]
  exclude_databases                 = []
}
```

```bash
export AWS_PROFILE=softwave
cd infra/terraform
terraform plan
terraform apply
git add ../postgres-backup/generated/targets.json
git commit -m "Add Postgres backup target"
```

Deploy that commit to the Docker host (or run Terraform from that checkout).
Terraform creates the bucket, applies the retention policy, extends the IAM
policy, and updates the manifest. The next backup run writes to the new bucket
without a script or image change. Use `include_databases`/`exclude_databases` to
send only selected databases to a target; the default `["*"]` sends all.

Removing a target is intentionally blocked by `prevent_destroy`. Do not
disable that protection just to tidy configuration. If you really intend to
decommission a target, first remove its use from Terraform deliberately, then
explicitly empty/delete the bucket through an approved, separately reviewed
operation. Terraform also does not manage the state bucket.

## Restore a database

This is the general procedure. Adapt the client/services that use the database.
Stop every client before replacing a database; never restore over a live
database. Roles and databases must exist first (the provision service creates
the n8n, WAHA, and backup roles; recreate future application roles/databases
from their deployment configuration). WAHA creates its own `waha_*` databases
on first use. The backup role alone cannot perform a restore, so use the
database owner or an administrative role as appropriate.

### Restore the n8n database

1. Download the dump and checksum from S3 using the administrative AWS CLI
   profile (the runtime key cannot read objects). Keep the original basenames
   for the checksum check:

   ```bash
   aws s3 cp s3://<BUCKET>/postgres/n8n/<path>/<n8n-timestamp>.dump . --profile softwave
   aws s3 cp s3://<BUCKET>/postgres/n8n/<path>/<n8n-timestamp>.dump.sha256 . --profile softwave
   sha256sum -c <n8n-timestamp>.dump.sha256
   ```

2. Stop the n8n processes and clear the Redis queue. Stopping n8n prevents
   writes; clearing the queue prevents stale queued executions from the old
   database being picked up after the restore:

   ```bash
   docker compose stop n8n n8n-worker
   docker compose exec n8n-redis sh -c \
     'REDISCLI_AUTH="$N8N_REDIS_PASSWORD" redis-cli FLUSHALL'
   ```

3. Recreate the n8n database and restore the dump. This example uses the n8n
   role and database names from `.env.example`; substitute your values if you
   changed them. The administrator password is already in the Postgres
   container environment:

   ```bash
   docker compose exec postgres sh -c \
     'PGPASSWORD="$POSTGRES_PASSWORD" dropdb --if-exists --force \
       --username "$POSTGRES_USER" n8n'
   docker compose exec postgres sh -c \
     'PGPASSWORD="$POSTGRES_PASSWORD" createdb --owner=n8n \
       --username "$POSTGRES_USER" n8n'
   docker compose exec -T postgres sh -c \
     'PGPASSWORD="$POSTGRES_PASSWORD" pg_restore --no-owner --role=n8n \
       --username "$POSTGRES_USER" --dbname n8n' < <n8n-timestamp>.dump
   ```

4. Start n8n and confirm the UI, decrypted credentials, and a workflow
   execution:

   ```bash
   docker compose up -d n8n n8n-worker
   docker compose logs -f n8n n8n-worker
   ```

The encryption key must still be the original `N8N_ENCRYPTION_KEY`; restoring
the dump alone does not restore credentials encrypted with a different key.
After a fresh-volume recovery, reinstall any community nodes that lived in the
n8n data volume.

### Restore the WAHA databases

WAHA uses more than one database: `waha_all` for shared configuration and one
database per session, such as `waha_gows_default`. The provision service creates
the WAHA role but not these databases, and `pg_dump` does not include
`CREATE DATABASE`. Restore every dumped `waha_*` database.

1. List and download each WAHA dump and checksum from S3 using the
   administrative AWS CLI profile, keeping the original basenames:

   ```bash
   aws s3 ls s3://<BUCKET>/postgres/ --profile softwave
   ```

   Download the dumps for `waha_all` and each session database (for example
   `waha_gows_default`), then verify each checksum as shown for n8n.

2. Stop WAHA so it cannot write while its databases are replaced:

   ```bash
   docker compose stop waha
   ```

3. Recreate and restore each database in turn. The example below uses `waha_all`
   and the default `waha` role from `.env.example`; substitute your role name
   if you changed `WAHA_DB_USER`, and repeat for every other `waha_*` database.
   The administrator password is already in the Postgres container environment:

   ```bash
   docker compose exec postgres sh -c \
     'PGPASSWORD="$POSTGRES_PASSWORD" dropdb --if-exists --force \
       --username "$POSTGRES_USER" waha_all'
   docker compose exec postgres sh -c \
     'PGPASSWORD="$POSTGRES_PASSWORD" createdb --owner=waha \
       --username "$POSTGRES_USER" waha_all'
   docker compose exec -T postgres sh -c \
     'PGPASSWORD="$POSTGRES_PASSWORD" pg_restore --no-owner --role=waha \
       --username "$POSTGRES_USER" --dbname waha_all' < <waha_all-timestamp>.dump
   ```

4. Start WAHA and confirm the existing session reconnects without a new QR
   scan:

   ```bash
   docker compose up -d waha
   docker compose logs -f waha
   ```

For an extension-bearing database (for example Immich), restore into the
compatible Immich image and create/update extensions with administrator
privileges according to that application's restore guide. Drop/recreate only
the affected database after stopping all of its clients.

For a complete cluster loss, start an empty Postgres volume and let
`postgres-provision` run first to create the n8n, WAHA, and backup roles.
Recreate the application databases, including `waha_all` and each
`waha_gows_*` database, then restore each database dump. The S3 dump set does
not contain role definitions, passwords, or the Postgres administrator role.

## Operations and limitations

- The backup image is built from the pinned Immich Postgres image, plus AWS
  CLI v2 and supercronic. Changing the Postgres digest means rebuilding the
  backup image as well; use the same digest for both.
- n8n runs in queue mode. The main process receives triggers/webhooks and the
  worker executes queued workflows. Scale workers with Compose (the worker has
  no fixed container name), but keep the same n8n version and encryption key
  across all main/worker processes:

  ```bash
  docker compose up -d --scale n8n-worker=2 n8n-worker
  ```

- To add another n8n worker while keeping this stack's existing settings, the
  service shares the encryption, database, Redis, and n8n data volume with the
  main process. Every worker must remain on the same image/version.
- Before upgrading n8n, Redis, Postgres, or WAHA, take a manual backup and
  verify that it restores. n8n only supports upgrading, not downgrading; follow
  each project's migration/release notes. Image tags and digests are
  intentionally pinned.
- WAHA uses the GOWS engine. Its session data is stored in Postgres, while
  received media is kept in the local `waha_media` volume for seven days
  (`WHATSAPP_FILES_LIFETIME=604800`). The Postgres backup job does not cover
  this media, and the separate Terraform media bucket is used only by the n8n
  archive workflow. Monitor the volume and increase the lifetime or clear old
  files as needed.
  GOWS can also sync substantial chat history into the `waha_*` session
  databases, so watch the Postgres database and backup sizes; optional
  history-sync limits require re-linking the session.
- Changing WAHA's engine requires logging out and re-pairing the WhatsApp
  session because session data is namespaced per engine. The WAHA image pin is
  amd64; use the arm image tag on an arm64 host.
- WAHA's dashboard and API are bound to `127.0.0.1:3000` by default. Use the SSH
  tunnel described above, and do not expose the port to the internet without a
  reverse proxy and TLS.
- `docker compose down -v` deletes the named volumes, including the live
  Postgres database and the WAHA media volume. It is not a backup operation.
  Use `docker compose down` without `-v` for an ordinary stop.
- Redis uses AOF and a named volume for restart persistence, but it is not an
  S3 backup target. Do not treat it as durable workflow state.
- The backup job has no automatic missed-run catch-up and no alerting. Monitor
  its logs or add an external heartbeat/alert if you need proactive failure
  notification.
- n8n runs its JavaScript task runner in the default internal mode. Its logs
  warn that internal task-runner mode is deprecated and that the bundled Python
  task runner is unavailable in this image. Standard JavaScript workflows work;
  if workflows require Python Code nodes or the external runner, add and
  configure n8n's separate task-runner launcher rather than changing the image
  ad hoc.
- The S3 backup IAM key is created manually and is not rotated automatically.
  To rotate it, create a second key, deploy it in `.env`, verify a backup, then
  delete the old key. The administrative credentials used for Terraform are
  separate and must never be stored in `.env`.
