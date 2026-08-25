#!/usr/bin/env bash
set -euo pipefail

DATA_HOME=${XDG_DATA_HOME:-"$HOME/.local/share"}
TARGET="$DATA_HOME/noctalia/plugins/codex_usage"

if command -v noctalia >/dev/null 2>&1; then
  noctalia msg plugins disable reariast128/codex_usage >/dev/null 2>&1 || true
fi

if [[ -L "$TARGET" ]]; then
  rm -- "$TARGET"
elif [[ -d "$TARGET" && -f "$TARGET/plugin.toml" ]]; then
  if ! grep -q '^id = "reariast128/codex_usage"$' "$TARGET/plugin.toml"; then
    printf 'El destino no contiene el plugin esperado: %s\n' "$TARGET" >&2
    exit 1
  fi
  rm -rf -- "$TARGET"
elif [[ -e "$TARGET" ]]; then
  printf 'El destino existe pero no es una instalación reconocible: %s\n' "$TARGET" >&2
  exit 1
else
  printf 'No hay una instalación local en %s\n' "$TARGET"
  exit 0
fi

if command -v noctalia >/dev/null 2>&1; then
  noctalia msg config-reload >/dev/null 2>&1 || true
fi

printf 'Plugin local eliminado de %s\n' "$TARGET"
