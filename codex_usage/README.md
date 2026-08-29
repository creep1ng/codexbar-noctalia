# Codex Usage para Noctalia v5

Plugin nativo de Noctalia v5 que muestra en la barra los límites de cinco horas y semanal de OpenAI Codex. Un panel nativo presenta porcentajes, resets, cuenta, fuente, créditos y versiones disponibles.

> Captura pendiente: widget compacto y panel detallado en temas claro y oscuro.

## Inicio rápido

1. Verifica CodexBar:

   ```bash
   codexbar usage --provider codex --source cli --format json
   ```

2. Instala el plugin como enlace de desarrollo:

   ```bash
   ./codex_usage/scripts/install-local.sh
   ```

3. Comprueba que Noctalia lo descubre y habilítalo:

   ```bash
   noctalia msg plugins list
   noctalia msg plugins enable reariast128/codex_usage
   ```

4. Abre Configuración de Noctalia, entra en la barra y agrega el widget `reariast128/codex_usage:usage`.

5. Prueba el panel por IPC:

   ```bash
   noctalia msg panel-toggle reariast128/codex_usage:details
   ```

## Requisitos

- Noctalia `5.0.0` o posterior.
- Codex CLI instalado y autenticado con una cuenta que exponga límites de suscripción.
- CodexBar CLI disponible en `PATH` o mediante una ruta absoluta.
- Linux. El plugin no depende de Waybar ni usa QML.

## Instalar CodexBar

En Arch Linux y CachyOS, el paquete oficial del proyecto en AUR es:

```bash
yay -S codexbar-cli
```

También se publican tarballs Linux y una fórmula Homebrew en [steipete/CodexBar](https://github.com/steipete/CodexBar). Después de instalar, verifica:

```bash
command -v codexbar
codexbar --version
codexbar usage --provider codex --source cli --format json
```

La respuesta actual de CodexBar es un arreglo JSON. El plugin también tolera un objeto único, campos opcionales ausentes, `null`, porcentajes como strings y aliases razonables de nombres de campos.

## Instalación local

El instalador crea por defecto un enlace en:

```text
~/.local/share/noctalia/plugins/codex_usage/
```

```bash
./codex_usage/scripts/install-local.sh
```

Para copiar los archivos en vez de enlazarlos:

```bash
./codex_usage/scripts/install-local.sh --copy
```

El directorio se resuelve desde `XDG_DATA_HOME` cuando está definido. El script nunca escribe en el directorio interno `materialized` de Noctalia.

## Fuente local `path`

Este repositorio usa el layout real de fuentes v5: `catalog.toml` en la raíz y `codex_usage/plugin.toml` en un subdirectorio. Registra la raíz del repositorio:

```bash
noctalia msg plugins source add codex-usage-dev path /ruta/al/repositorio
noctalia msg plugins list
noctalia msg plugins enable reariast128/codex_usage
```

No mantengas simultáneamente el enlace de instalación local y la fuente `path` para el mismo ID: la fuente local implícita tiene mayor precedencia y ocultará la otra copia.

## Uso

- Clic izquierdo en el widget: alterna el panel `reariast128/codex_usage:details`.
- Clic derecho: solicita una actualización inmediata al servicio compartido.
- Tooltip: muestra límites, última actualización, próxima consulta y resets.
- IPC de actualización:

  ```bash
  noctalia msg plugin reariast128/codex_usage:service all refresh
  ```

El servicio es el único entry que ejecuta CodexBar. Widget y panel reciben copias del snapshot mediante `noctalia.state`, por lo que nunca generan consultas independientes.

## Configuración

Abre Configuración > Plugins y usa el engranaje de `Codex Usage`.

| Opción | Predeterminado | Rango o efecto |
| --- | --- | --- |
| `codexbar_path` | `codexbar` | Comando en `PATH` o ruta absoluta, incluso con espacios |
| `source` | `cli` | Codex CLI local; no se habilitan fuentes web |
| `refresh_interval_seconds` | `300` | Entre 30 y 3600 segundos |
| `show_five_hour` | `true` | Muestra la ventana de cinco horas |
| `show_weekly` | `true` | Muestra la ventana semanal |
| `compact_mode` | `false` | Reduce las etiquetas de la barra |
| `warning_threshold` | `75` | Usa el rol temático `tertiary` |
| `critical_threshold` | `90` | Usa el rol temático `error` |

Los cambios se aplican en caliente. El servicio implementa `onConfigChanged`; widget y panel son reconstruidos por Noctalia según el contrato v5.

## Validación

Instala las herramientas en CachyOS:

```bash
yay -S luau stylua taplo-cli shellcheck shfmt jq
```

Ejecuta todas las comprobaciones offline:

```bash
./codex_usage/scripts/verify.sh
```

Con el plugin instalado, habilitado y su servicio activo:

```bash
./codex_usage/scripts/verify.sh --live
noctalia msg panel-toggle reariast128/codex_usage:details
```

El modo live confirma descubrimiento, ejecuta el self-test del adaptador con siete fixtures y espera una actualización productiva con límite semanal. El self-test cubre JSON completo, campos opcionales ausentes, `null`, cuentas que sólo exponen el límite semanal, el error de compatibilidad conocido entre CodexBar y Codex CLI, otro error de proveedor genérico y JSON inválido.

## Matriz de pruebas manuales

| Caso | Procedimiento | Resultado esperado |
| --- | --- | --- |
| CodexBar inexistente | Configura `codexbar_path` con una ruta inexistente | Mensaje específico de ejecutable no encontrado |
| Exit code no cero | Configura una ruta a un script que termine con `exit 7` | Error de consulta; detalle técnico con código 7 |
| Timeout | Configura una ruta a un script que duerma más de 20 segundos | Error de timeout; la UI conserva datos previos |
| Ruta con espacios | Enlaza CodexBar dentro de un directorio con espacios y usa su ruta absoluta | La consulta funciona sin dividir la ruta |
| Actualización manual | Clic derecho o evento IPC `refresh` | Estado loading y una nueva lectura |
| Actualización periódica | Espera el intervalo configurado | Cambia la hora de última actualización |
| Concurrencia | Envía varios `refresh` durante una consulta | Sólo una consulta activa y una repetición en cola |
| Último valor válido | Obtén datos y luego fuerza un error | Los porcentajes anteriores permanecen marcados como stale |
| Umbrales | Usa fixtures o valores de 75% y 90% | Advertencia en 75%; crítico en 90% |

Para crear una ruta de prueba con espacios sin copiar credenciales:

```bash
mkdir -p "$HOME/Tools/Codex Bar"
ln -s "$(command -v codexbar)" "$HOME/Tools/Codex Bar/codexbar"
```

Configura luego `codexbar_path` como `$HOME/Tools/Codex Bar/codexbar` usando la ruta absoluta expandida.

## Diagnóstico

Comprueba binario, JSON y manifiesto:

```bash
command -v codexbar
codexbar --version
codexbar usage --provider codex --source cli --format json | jq .
noctalia plugins lint ./codex_usage
noctalia msg plugins list
```

Activa logs detallados y sigue el proceso Noctalia en el journal de usuario:

```bash
noctalia msg log-level-set debug
journalctl --user -f _COMM=noctalia
```

Restaura el nivel normal al terminar:

```bash
noctalia msg log-level-set info
```

El plugin nunca registra stdout, stderr, email, identidad ni mensajes brutos de CodexBar. Los logs sólo contienen categorías de fallo, códigos y el resultado agregado del self-test.

### CodexBar no encontrado

```text
CodexBar no encontrado. Configura su ruta en los ajustes del plugin.
```

Verifica `command -v codexbar`. Si el comando no está en el entorno heredado por Noctalia, configura la ruta absoluta mostrada por ese comando.

### CodexBar falla

El panel muestra `No fue posible consultar el uso de Codex.` y ofrece un detalle técnico plegable. Ejecuta el comando inicial en una terminal para confirmar autenticación y salida JSON sin compartir su contenido, porque puede incluir email e identidad.

Cuando el panel indique que actualices CodexBar para que sea compatible con tu Codex CLI, instala una versión de CodexBar que incluya la corrección de compatibilidad de Codex CLI y vuelve a ejecutar:

```bash
codexbar --version
codexbar usage --provider codex --source cli --format json
```

El plugin no sustituye ni modifica el protocolo interno entre CodexBar y Codex CLI.

### El widget no aparece

1. Confirma `reariast128/codex_usage` en `noctalia msg plugins list`.
2. Habilita el plugin con `noctalia msg plugins enable reariast128/codex_usage`.
3. Recarga configuración con `noctalia msg config-reload`.
4. Agrega `reariast128/codex_usage:usage` desde el selector de widgets de la barra.

## Actualización

Con instalación enlazada, los cambios `.luau` se recargan automáticamente. Después de modificar `plugin.toml` o `catalog.toml` ejecuta:

```bash
noctalia msg config-reload
```

Con instalación copiada, vuelve a instalar después de desinstalar. Para una fuente git publicada se usaría `noctalia msg plugins update <nombre-de-fuente>`.

## Desinstalación

```bash
./codex_usage/scripts/uninstall-local.sh
```

Si registraste una fuente path, elimínala por separado:

```bash
noctalia msg plugins source remove codex-usage-dev
```

## Compatibilidad y seguridad

- Compatible exclusivamente con el sistema de plugins de Noctalia v5.
- No es compatible con Noctalia v4.
- No usa QML, `manifest.json`, Waybar ni APIs web de ChatGPT.
- Sólo ejecuta CodexBar con `--source cli` y no lee cookies, tokens ni archivos de autenticación.
- No persiste datos de uso ni incorpora telemetría. Las verificaciones live escriben sólo resultados booleanos efímeros, correlacionados con UUID, en `$XDG_RUNTIME_DIR`; `verify.sh --live` los elimina al validarlos.
- El timeout externo es de 20 segundos y el intervalo mínimo es de 30 segundos.
- La API v5 de procesos recibe un comando string, no un arreglo de argumentos. El plugin cita de forma estricta la ruta y los valores configurables para conservar rutas con espacios y evitar interpolación insegura.

## Licencia

MIT. Consulta [LICENSE](LICENSE).
