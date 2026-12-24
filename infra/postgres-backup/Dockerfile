# The database image supplies pg_dump/pg_restore matching the server, including
# the vector extensions. The caller must pass the exact digest used by Compose.
ARG POSTGRES_IMAGE
FROM ${POSTGRES_IMAGE}

ARG AWS_CLI_VERSION=2.44.8
ARG SUPERCRONIC_VERSION=v0.2.52

USER root

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      curl \
      jq \
      tzdata \
      unzip \
      util-linux \
 && rm -rf /var/lib/apt/lists/*

# Keep the architecture-specific downloads in step with the base image.
# The supercronic hashes are the asset hashes published for v0.2.52.
RUN set -eu; \
    case "$(dpkg --print-architecture)" in \
      amd64) aws_arch=x86_64; supercronic_arch=amd64; supercronic_sha256=e618162b8c48b42027460defcfebf68349011c99c65e263a9965623a035be48f ;; \
      arm64) aws_arch=aarch64; supercronic_arch=arm64; supercronic_sha256=24b5a952bd025cb4d49f900b9c68e3d7c525e155296b08457cb9bc6514be2a1d ;; \
      *) echo "Unsupported architecture: $(dpkg --print-architecture)" >&2; exit 1 ;; \
    esac; \
    curl -fsSL -o /tmp/awscli.zip \
      "https://awscli.amazonaws.com/awscli-exe-linux-${aws_arch}-${AWS_CLI_VERSION}.zip"; \
    unzip -q /tmp/awscli.zip -d /tmp; \
    /tmp/aws/install --bin-dir /usr/local/bin --install-dir /usr/local/aws-cli --update; \
    curl -fsSL -o /usr/local/bin/supercronic \
      "https://github.com/aptible/supercronic/releases/download/${SUPERCRONIC_VERSION}/supercronic-linux-${supercronic_arch}"; \
    echo "${supercronic_sha256}  /usr/local/bin/supercronic" | sha256sum -c -; \
    chmod 0755 /usr/local/bin/supercronic; \
    rm -rf /tmp/aws /tmp/awscli.zip

RUN install -d -o postgres -g postgres -m 0700 /var/lib/postgres-backup \
 && install -d -m 0755 /etc/postgres-backup /etc/supercronic

COPY postgres-backup.sh /usr/local/bin/postgres-backup
COPY crontab /etc/supercronic/crontab

RUN chmod 0755 /usr/local/bin/postgres-backup \
 && chmod 0644 /etc/supercronic/crontab

ENV HOME=/var/lib/postgres-backup \
    TZ=Asia/Kolkata

# The base image has a Postgres-specific health check and entrypoint. Neither
# applies to a scheduled backup process.
HEALTHCHECK NONE
USER postgres
ENTRYPOINT ["/usr/local/bin/supercronic", "-passthrough-logs", "/etc/supercronic/crontab"]
