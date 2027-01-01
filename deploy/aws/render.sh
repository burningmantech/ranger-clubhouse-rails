#!/usr/bin/env bash
# Print a task definition with this account's values (deploy/aws/env) in place of its @NAME@
# placeholders, so the tracked files name no account, host, bucket, role or inbox.
#
#   deploy/aws/render.sh deploy/aws/dbshell-task-definition.json
set -euo pipefail
env_file="$(dirname "$0")/env"
[ -f "$env_file" ] || { echo "$env_file is missing: copy env.example beside it and fill it in." >&2; exit 1; }
. "$env_file"
jq -e --arg ACCOUNT "${ACCOUNT:?}" --arg DB_HOST "${DB_HOST:?}" --arg S3_BUCKET "${S3_BUCKET:?}" \
  --arg EXECUTION_ROLE "${EXECUTION_ROLE:?}" --arg TASK_ROLE "${TASK_ROLE:?}" \
  --arg MAIL_TEST_ADDRESS "${MAIL_TEST_ADDRESS:?}" '
  walk(if type == "string" then gsub("@(?<n>[A-Z0-9_]+)@"; $ARGS.named[.n] // error("No value for @\(.n)@")) else . end)
' "$1"
