#!/bin/sh
set -eu

config_dir=$1
schema_dir=$2
credentials_dir=$3

service_entry=$(awk -v service="$SERVICE" '$1 == service { print; found = 1; exit } END { exit !found }' \
    "$config_dir/ServiceDatabases.txt")
read -r service database init_user app_user <<EOF
$service_entry
EOF

export PGDATABASE="$database"
revision=$(cat "$schema_dir/revision")
schema_files=$(cd "$schema_dir" && sha256sum Init.sql GrantApplicationAccess.sql InitializeServiceSchema.sql)
schema_hash=$(printf '%s\n' "$schema_files" | sha256sum)
schema_hash=${schema_hash%% *}
printf 'Initializing %s in %s at %s\n' "$service" "$database" "$revision"

PGUSER="$init_user" PGPASSWORD="$(cat "$credentials_dir/init")" \
    psql -q -X -v ON_ERROR_STOP=1 -v schema_file=InitializeServiceSchema.sql \
    -v schema_version=1 -v sql_sha256="$schema_hash" -f "$schema_dir/InitializeDatabase.sql"

PGUSER="$app_user" PGPASSWORD="$(cat "$credentials_dir/app")" \
    psql -q -X -v ON_ERROR_STOP=1 -f "$schema_dir/VerifyReadiness.sql"

printf 'Verified %s schema access as %s at %s\n' "$service" "$app_user" "$revision"
