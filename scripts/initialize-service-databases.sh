#!/usr/bin/env bash
set -euo pipefail

sources=sql/service-schemas.json
schemas=$(mktemp -d "${RUNNER_TEMP:-/tmp}/mecanica-service-sql.XXXXXX")
trap 'rm -rf -- "$schemas"' EXIT

wait_for_initialization() {
    local job=$1 status deadline=$((SECONDS + 210))
    while true; do
        status=$(kubectl -n database-init get job "$job" -o 'jsonpath={.status.conditions[?(@.status=="True")].type}')
        if [[ $status == *Complete* ]]; then
            kubectl -n database-init logs "job/$job"
            return
        fi
        if [[ $status == *Failed* ]] || (( SECONDS >= deadline )); then
            echo "::error::A inicialização falhou em $job."
            kubectl -n database-init describe job "$job" || true
            kubectl -n database-init logs "job/$job" || true
            return 1
        fi
        sleep 3
    done
}

entries=$(jq -er 'to_entries[] | [.key, .value.repository, .value.revision] | @tsv' "$sources")
printf '\n### Inicialização dos bancos dos microsserviços\n\n' >> "$GITHUB_STEP_SUMMARY"
while IFS=$'\t' read -r service repository revision; do
    if [[ ! $service =~ ^[a-z][a-z-]*$ || ! $repository =~ ^GerenciamentoMecanica[A-Za-z]+$ || ! $revision =~ ^[0-9a-f]{40}$ ]]; then
        echo "::error::A fonte versionada do schema de $service é inválida."
        exit 1
    fi

    job="database-init-$service"
    schema="$schemas/$service"
    mkdir "$schema"
    echo "Inicializando $service a partir de $repository@$revision"
    for file in Init.sql GrantApplicationAccess.sql; do
        curl --fail --silent --show-error --retry 3 --max-time 30 --output "$schema/$file" \
            "https://raw.githubusercontent.com/pknfelps/$repository/$revision/sql/$file"
    done
    jq -er --arg service "$service" '.[$service].readiness | strings | select(length > 0)' "$sources" \
        > "$schema/VerifyReadiness.sql"

    kubectl -n database-init delete job "$job" --ignore-not-found=true --wait=true --timeout=90s
    kubectl -n database-init create configmap "$job-sql" --dry-run=client -o json \
        --from-file="$schema/Init.sql" --from-file="$schema/GrantApplicationAccess.sql" \
        --from-file="$schema/VerifyReadiness.sql" --from-literal="revision=$revision" \
        --from-file=sql/InitializeDatabase.sql --from-file=sql/InitializeServiceSchema.sql \
        --from-file=sql/InitializeServiceDatabase.sh |
        jq '.metadata.labels = {"app.kubernetes.io/part-of":"mecanica-database","app.kubernetes.io/component":"service-initialization"}' |
        kubectl -n database-init apply -f -

    sed "s/service-placeholder/$service/g" k8s/service-database-init.yaml | kubectl -n database-init apply -f -
    wait_for_initialization "$job"
    printf -- '- %s `%s` passou na verificação de readiness em `%s`.\n' \
        "$repository" "$revision" "$job" >> "$GITHUB_STEP_SUMMARY"
done <<< "$entries"
