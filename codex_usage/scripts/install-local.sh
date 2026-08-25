#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PLUGIN_DIR=$(dirname -- "$SCRIPT_DIR")
DATA_HOME=${XDG_DATA_HOME:-"$HOME/.local/share"}
TARGET_PARENT="$DATA_HOME/noctalia/plugins"
TARGET="$TARGET_PARENT/codex_usage"
MODE=${1:---link}

if [[ "$MODE" != "--link" && "$MODE" != "--copy" ]]; then
  printf 'Uso: %s [--link|--copy]\n' "$0" >&2
  exit 2
fi

mkdir -p -- "$TARGET_PARENT"

if [[ -L "$TARGET" ]]; then
  rm -- "$TARGET"
elif [[ -e "$TARGET" ]]; then
  printf 'El destino ya existe y no es un enlace: %s\n' "$TARGET" >&2
  printf 'Usa scripts/uninstall-local.sh antes de reemplazarlo.\n' >&2
  exit 1
fi

if [[ "$MODE" == "--copy" ]]; then
  cp -a -- "$PLUGIN_DIR" "$TARGET"
  printf 'Plugin copiado en %s\n' "$TARGET"
else
  ln -s -- "$PLUGIN_DIR" "$TARGET"
  printf 'Plugin enlazado en %s -> %s\n' "$TARGET" "$PLUGIN_DIR"
fi

if command -v noctalia >/dev/null 2>&1; then
  noctalia msg config-reload >/dev/null 2>&1 || true
  printf '\nPlugins descubiertos:\n'
  noctalia msg plugins list || true
fi

printf '\nHabilita el plugin con:\n'
printf '  noctalia msg plugins enable reariast128/codex_usage\n'
