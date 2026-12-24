#!/usr/bin/env bash
#
# Dump each selected database and upload it to every S3 target that selects it.
# Terraform generates the target manifest; this script never contains bucket
# names, prefixes, or AWS credentials.
#
set -Eeuo pipefail

readonly TARGETS_FILE="${BACKUP_TARGETS_FILE:-/etc/postgres-backup/targets.json}"
readonly WORK_DIR="${BACKUP_TEMP_DIR:-/var/lib/postgres-backup}"

run_dir=""

log() {
  local level=$1
  shift
  printf '%s %-5s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$level" "$*"
}

die() {
  log ERROR "$*" >&2
  exit 1
}

cleanup() {
  if [[ -n "$run_dir" ]]; then
    rm -rf -- "$run_dir" || true
  fi
}

contains() {
  local needle=$1
  shift
  local item
  for item in "$@"; do
    if [[ "$item" == "$needle" ]]; then
      return 0
    fi
  done
  return 1
}

require_environment() {
  local name
  for name in PGHOST PGPORT PGUSER PGPASSWORD AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY; do
    if [[ -z "${!name:-}" ]]; then
      die "$name must be set"
    fi
  done
}

require_commands() {
  local name
  for name in aws flock jq pg_dump pg_restore psql sha256sum; do
    command -v "$name" >/dev/null 2>&1 || die "required command not found: $name"
  done
}

validate_manifest() {
  local manifest=$1
  jq -e '
    type == "object"
    and .version == 1
    and (.targets | type == "array")
    and (.targets | length > 0)
    and ([.targets[].name] | length == (unique | length))
    and all(.targets[];
      (.name | type == "string" and length > 0)
      and (.bucket | type == "string" and length > 0)
      and (.region | type == "string" and length > 0)
      and (.prefix | type == "string")
      and (.includeDatabases | type == "array" and length > 0)
      and all(.includeDatabases[]; type == "string" and length > 0)
      and (.excludeDatabases | type == "array")
      and all(.excludeDatabases[]; type == "string" and length > 0)
    )
  ' "$manifest" >/dev/null 2>&1 \
    || die "invalid target manifest: $manifest"
}

validate_targets() {
  local manifest=$1
  shift
  local -a databases=("$@")
  local target include db
  local -a target_names includes excludes

  mapfile -t target_names < <(jq -r '.targets[].name' "$manifest")

  for target in "${target_names[@]}"; do
    mapfile -t includes < <(
      jq -r --arg target "$target" \
        '.targets[] | select(.name == $target) | .includeDatabases[]' "$manifest"
    )
    mapfile -t excludes < <(
      jq -r --arg target "$target" \
        '.targets[] | select(.name == $target) | .excludeDatabases[]' "$manifest"
    )

    for include in "${includes[@]}"; do
      if [[ "$include" != "*" ]] && ! contains "$include" "${databases[@]}"; then
        die "target '$target' includes database '$include', which does not exist"
      fi
    done

    local selected=0
    if contains "*" "${includes[@]}"; then
      for db in "${databases[@]}"; do
        if ! contains "$db" "${excludes[@]}"; then
          selected=1
          break
        fi
      done
    else
      for include in "${includes[@]}"; do
        if ! contains "$include" "${excludes[@]}"; then
          selected=1
        fi
      done
    fi

    if (( selected == 0 )); then
      die "target '$target' selects no databases"
    fi
  done
}

targets_for_database() {
  local manifest=$1
  local database=$2
  jq -r --arg database "$database" '
    .targets[]
    | select(
        (
          ((.includeDatabases | index("*")) != null)
          or ((.includeDatabases | index($database)) != null)
        )
        and ((.excludeDatabases | index($database)) == null)
      )
    | .name
  ' "$manifest"
}

target_metadata() {
  local manifest=$1
  local target=$2
  jq -r --arg target "$target" '
    .targets[]
    | select(.name == $target)
    | [.bucket, .region, .prefix]
    | @tsv
  ' "$manifest"
}

upload_database() {
  local manifest=$1
  local dump_path=$2
  local checksum_path=$3
  local dump_key_prefix=$4
  local dump_name=$5
  local target=$6
  local metadata bucket region prefix dump_key checksum_key

  metadata="$(target_metadata "$manifest" "$target")"
  IFS=$'\t' read -r bucket region prefix <<< "$metadata"

  if [[ -z "$bucket" || -z "$region" ]]; then
    log ERROR "target '$target' has incomplete bucket/region metadata"
    return 1
  fi

  prefix="${prefix#/}"
  prefix="${prefix%/}"

  if [[ -n "$prefix" ]]; then
    dump_key="${prefix}/${dump_key_prefix}/${dump_name}"
  else
    dump_key="${dump_key_prefix}/${dump_name}"
  fi
  checksum_key="${dump_key}.sha256"

  log INFO "uploading to s3://${bucket}/${dump_key}"
  if ! aws --region "$region" s3 cp "$dump_path" "s3://${bucket}/${dump_key}" \
    --only-show-errors --no-progress; then
    log ERROR "upload failed for s3://${bucket}/${dump_key}"
    return 1
  fi

  log INFO "uploading checksum to s3://${bucket}/${checksum_key}"
  if ! aws --region "$region" s3 cp "$checksum_path" "s3://${bucket}/${checksum_key}" \
    --only-show-errors --no-progress; then
    log ERROR "upload failed for s3://${bucket}/${checksum_key}"
    return 1
  fi
}

main() {
  require_environment
  require_commands

  mkdir -p -- "$WORK_DIR"
  exec 9>"${WORK_DIR}/backup.lock"
  if ! flock -n 9; then
    die "another backup run is already in progress"
  fi

  run_dir="$(mktemp -d "${WORK_DIR}/run.XXXXXX")"
  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM

  [[ -r "$TARGETS_FILE" ]] || die "target manifest is missing or unreadable: $TARGETS_FILE"
  local manifest="${run_dir}/targets.json"
  cp -- "$TARGETS_FILE" "$manifest"
  validate_manifest "$manifest"

  local database_output
  if ! database_output="$(
    psql --no-psqlrc --set=ON_ERROR_STOP=1 --tuples-only --no-align \
      --dbname=postgres --command \
      "SELECT datname FROM pg_database WHERE datallowconn AND NOT datistemplate ORDER BY datname"
  )"; then
    die "could not list Postgres databases"
  fi

  local -a databases=()
  if [[ -n "$database_output" ]]; then
    mapfile -t databases <<< "$database_output"
  fi
  if (( ${#databases[@]} == 0 )); then
    die "no connectable, non-template Postgres databases were found"
  fi

  validate_targets "$manifest" "${databases[@]}"

  local run_timestamp year month day failed=0
  run_timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
  year="${run_timestamp:0:4}"
  month="${run_timestamp:4:2}"
  day="${run_timestamp:6:2}"

  local db db_key dump_name dump_path checksum_path key_prefix
  local target
  local -a matching_targets

  for db in "${databases[@]}"; do
    mapfile -t matching_targets < <(targets_for_database "$manifest" "$db")
    if (( ${#matching_targets[@]} == 0 )); then
      log INFO "no target selects database '$db'; skipping"
      continue
    fi

    db_key="$(jq -rn --arg database "$db" '$database | @uri')"
    dump_name="${db_key}-${run_timestamp}.dump"
    dump_path="${run_dir}/${dump_name}"
    checksum_path="${dump_path}.sha256"
    key_prefix="${db_key}/${year}/${month}/${day}"

    log INFO "dumping database '$db'"
    if ! pg_dump --format=custom --compress=6 --no-password \
      --dbname="$db" --file="$dump_path"; then
      log ERROR "dump failed for database '$db'"
      failed=1
      rm -f -- "$dump_path" "$checksum_path"
      continue
    fi

    if ! pg_restore --list "$dump_path" >/dev/null; then
      log ERROR "dump validation failed for database '$db'"
      failed=1
      rm -f -- "$dump_path" "$checksum_path"
      continue
    fi

    if ! (cd "$run_dir" && sha256sum "$dump_name" > "${dump_name}.sha256"); then
      log ERROR "could not calculate checksum for database '$db'"
      failed=1
      rm -f -- "$dump_path" "$checksum_path"
      continue
    fi

    for target in "${matching_targets[@]}"; do
      if ! upload_database "$manifest" "$dump_path" "$checksum_path" \
        "$key_prefix" "$dump_name" "$target"; then
        log ERROR "upload failed for database '$db' to target '$target'"
        failed=1
      else
        log INFO "upload complete for database '$db' to target '$target'"
      fi
    done

    rm -f -- "$dump_path" "$checksum_path"
  done

  if (( failed != 0 )); then
    die "backup run completed with failures"
  fi
  log INFO "backup run completed successfully"
}

main "$@"
