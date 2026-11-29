# The Job supplies the database inventory and temporary credentials.
set -eu
sql_dir=$1
credentials_dir=$2

while read -r service database init_user app_user; do
    init_password=$(cat "$credentials_dir/$service-init")
    app_password=$(cat "$credentials_dir/$service")
    if [ "${#init_password}" -lt 32 ] || [ "${#app_password}" -lt 32 ]; then
        echo "Database role passwords must contain at least 32 characters ($service)" >&2
        exit 1
    fi

    # psql derives the SCRAM verifiers locally and reads credentials from stdin.
    printf '%s\n' "$init_password" "$init_password" "$app_password" "$app_password" |
        psql -q -X -v ON_ERROR_STOP=1 -v VERBOSITY=terse -v SHOW_CONTEXT=never \
            -v service_database="$database" -v init_user="$init_user" -v app_user="$app_user" \
            -f "$sql_dir/ProvisionServiceDatabase.sql"

    PGDATABASE="$database" psql -q -X -v ON_ERROR_STOP=1 --single-transaction \
        -v init_user="$init_user" -v app_user="$app_user" -f "$sql_dir/GrantServiceSchema.sql"
    printf 'Provisioned service database %s\n' "$database"
done < "$sql_dir/ServiceDatabases.txt"
