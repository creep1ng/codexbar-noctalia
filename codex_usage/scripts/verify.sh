#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PLUGIN_DIR=$(dirname -- "$SCRIPT_DIR")
REPO_DIR=$(dirname -- "$PLUGIN_DIR")
LIVE=false

if [[ ${1:-} == "--live" ]]; then
  LIVE=true
elif [[ $# -gt 0 ]]; then
  printf 'Uso: %s [--live]\n' "$0" >&2
  exit 2
fi

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'Falta la herramienta requerida: %s\n' "$1" >&2
    exit 1
  fi
}

for command in noctalia taplo luau-compile stylua shellcheck shfmt jq; do
  require_command "$command"
done

printf '[1/7] Validando TOML...\n'
taplo lint --no-schema "$REPO_DIR/catalog.toml" "$PLUGIN_DIR/plugin.toml"

printf '[2/7] Ejecutando linter oficial de Noctalia...\n'
noctalia plugins lint "$REPO_DIR"

printf '[3/7] Compilando scripts Luau...\n'
for script in "$PLUGIN_DIR"/*.luau; do
  luau-compile "$script" >/dev/null
done

printf '[4/7] Verificando formato Luau...\n'
stylua --check --syntax Luau "$PLUGIN_DIR"/*.luau

printf '[5/7] Analizando scripts shell...\n'
shellcheck "$SCRIPT_DIR"/*.sh

printf '[6/7] Verificando formato shell...\n'
shfmt -d -i 2 -ci "$SCRIPT_DIR"/*.sh

printf '[7/7] Validando fixtures JSON...\n'
jq empty \
  "$PLUGIN_DIR/fixtures/codexbar-valid.json" \
  "$PLUGIN_DIR/fixtures/codexbar-minimal.json" \
  "$PLUGIN_DIR/fixtures/codexbar-null-fields.json" \
  "$PLUGIN_DIR/fixtures/codexbar-weekly-only.json" \
  "$PLUGIN_DIR/fixtures/codexbar-provider-compatibility-error.json" \
  "$PLUGIN_DIR/fixtures/codexbar-provider-generic-error.json"
jq -e '.[0].usage.primary.usedPercent == 32 and .[0].usage.secondary.usedPercent == 47' \
  "$PLUGIN_DIR/fixtures/codexbar-valid.json" >/dev/null
jq -e '.[0].usage.primary.used_percent == "12.5%" and .[0].usage.secondary.remaining_percent == "54%"' \
  "$PLUGIN_DIR/fixtures/codexbar-minimal.json" >/dev/null
jq -e '.[0].usage.primary == null and .[0].usage.secondary == null' \
  "$PLUGIN_DIR/fixtures/codexbar-null-fields.json" >/dev/null
jq -e '.[0].usage.primary == null and .[0].usage.secondary.windowMinutes == 10080 and .[0].usage.secondary.usedPercent == 1' \
  "$PLUGIN_DIR/fixtures/codexbar-weekly-only.json" >/dev/null
jq -e '.[0].error.kind == "provider" and .[0].error.message == "Codex returned invalid data: codex app-server closed stdout"' \
  "$PLUGIN_DIR/fixtures/codexbar-provider-compatibility-error.json" >/dev/null
jq -e '.[0].error.kind == "provider" and .[0].error.message == "Codex returned invalid data: unrelated provider failure"' \
  "$PLUGIN_DIR/fixtures/codexbar-provider-generic-error.json" >/dev/null
grep -Fq 'Actualiza CodexBar a una versión con la corrección de compatibilidad de Codex CLI.' \
  "$PLUGIN_DIR/service.luau"
if jq empty "$PLUGIN_DIR/fixtures/codexbar-invalid.json" >/dev/null 2>&1; then
  printf 'El fixture inválido fue aceptado inesperadamente.\n' >&2
  exit 1
fi

if [[ "$LIVE" == true ]]; then
  printf '\nValidando instancia activa...\n'
  plugin_list=$(noctalia msg plugins list)
  if [[ "$plugin_list" != *"reariast128/codex_usage"* ]]; then
    printf 'Noctalia no descubre reariast128/codex_usage.\n' >&2
    exit 1
  fi
  if [[ -z ${XDG_RUNTIME_DIR:-} || ! -r /proc/sys/kernel/random/uuid ]]; then
    printf 'El modo live requiere XDG_RUNTIME_DIR y /proc/sys/kernel/random/uuid.\n' >&2
    exit 1
  fi

  token=$(</proc/sys/kernel/random/uuid)
  token=${token//-/}
  self_test_file="$XDG_RUNTIME_DIR/noctalia-codex-usage-self-test-$token.json"
  refresh_file="$XDG_RUNTIME_DIR/noctalia-codex-usage-refresh-$token.json"

  cleanup_live_results() {
    rm -f -- "$self_test_file" "$refresh_file"
  }
  trap cleanup_live_results EXIT
  cleanup_live_results

  wait_for_result() {
    local path=$1
    local attempts=$2
    local attempt
    for ((attempt = 0; attempt < attempts; attempt++)); do
      if [[ -f "$path" ]] && jq -e . "$path" >/dev/null 2>&1; then
        return 0
      fi
      sleep 0.1
    done
    return 1
  }

  noctalia msg plugin reariast128/codex_usage:service all self-test "$token"
  if ! wait_for_result "$self_test_file" 50; then
    printf 'El servicio no publicó el resultado correlacionado del self-test.\n' >&2
    exit 1
  fi
  jq -e '.passed == true and (.failures | length == 0)' "$self_test_file" >/dev/null

  noctalia msg plugin reariast128/codex_usage:service all refresh "$token"
  if ! wait_for_result "$refresh_file" 650; then
    printf 'La actualización productiva no terminó dentro de 65 segundos.\n' >&2
    exit 1
  fi
  if ! jq -e '.success == true and .has_weekly == true' "$refresh_file" >/dev/null; then
    error_kind=$(jq -r 'if .success == true then "missing_limits" else (.error_kind // "unknown") end' "$refresh_file")
    printf 'La actualización productiva falló: %s\n' "$error_kind" >&2
    exit 1
  fi
  printf 'Self-test y actualización productiva confirmados.\n'
fi

printf '\nTodas las validaciones offline aprobaron.\n'
