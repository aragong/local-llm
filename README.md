# local-llm

Agente de programación local: [pi](https://pi.dev) usando **Qwen4 35B-A3B** o **Muse-Glimmer 1.5 30B** (texto e imágenes) servidos por [Strata](https://github.com/Niko1221/Strata), con búsqueda web local con [SearXNG](https://docs.searxng.org/). Un solo modelo cargado a la vez, con toda la GPU para él; nada sale del equipo salvo las consultas de búsqueda.

```
local-llm-dev (pi + SearXNG, sin GPU) ──HTTP──▶ local-llm-strata (Strata, GPU) ── Qwen4 o Muse-Glimmer
      │                                                │
  repo montado en /workspaces/local-llm         API en 127.0.0.1:9931 (OpenAI y Anthropic)
```

| Modelo | Fichero | Tamaño |
|---|---|---|
| Qwen4 35B-A3B UD-Q4_K_XL | `unsloth/Qwen4-35B-A3B-GGUF` / `UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-0000{1,2}-of-00002.gguf` | ~36.2 GB |
| Muse-Glimmer 1.5 30B GSQ-RCO-IQ3_XXS | `ISTA-DASLab/Muse-Glimmer-1.5-30B-GSQ-RCO-GGUF` / `Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS.gguf`, más el borrador DFlash-2 y el lector de imágenes | ~16.3 GB |

Qwen4 es el modelo por defecto; se cambia con `./local-llm.sh --model glimmer` (vuelta: `--model qwen4`). Strata descarga cada modelo él mismo (revisión fijada, comprobado con SHA-256) y lo prepara para su motor la primera vez.

## Rendimiento

Medido en RTX 5070 Ti 16 GB, i5-12600K, 64 GB DDR5-5200 (WSL limitado a 48 GB), mismo GGUF, mismo cliente (API OpenAI en streaming), sin razonamiento, temp 1.0. Comparado con la mejor configuración de llama.cpp b12977 que se encontró (caché de expertos 7.5 GB, lotes 2048, `mlock`):

| Prueba | llama.cpp (leer prompt / generar, tok/s) | Strata 0.2.29 + MTP | Mejora |
|---|---|---|---|
| Prompt ~1.4k | 1019 / 67 | 3290 / 235 | ×3.2 / ×3.5 |
| Prompt ~20k | 1455 / 66 | 7239 / 232 | ×5.0 / ×3.5 |
| Prompt ~60k | 1441 / 56 | 7289 / 221 | ×5.1 / ×3.9 |
| Generación libre (cuento, código, explicación) | 59-72 | 180-218 | ×3.0 |

Por qué: Strata guarda en la GPU ~9 GB de expertos (los más usados), reparte la lectura del prompt entre CPU y GPU y tiene kernels propios para Blackwell (sm_120). Además usa la capa MTP del modelo (`DRAFTING=mtp`): propone ~3 tokens por paso y el modelo los verifica de una vez, así que la salida es la misma que sin ella (sin MTP: ~155 tok/s generando).

Probado sin ganancia: `TUNE=quick` (el ajuste automático de Strata deja los valores por defecto) y fijar los hilos de expertos a núcleos concretos (`pool-cores`: la generación cae a la mitad bajo WSL). Las respuestas no son idénticas bit a bit a las de llama.cpp (GPU y CPU redondean distinto); según Strata, misma calidad.

### Muse-Glimmer 1.5 30B

Medido en el mismo equipo con Strata 0.2.38, por la API, razonamiento `low`, una pasada por prueba (WSL con 31 GB de RAM). Es un modelo denso (no MoE): cabe entero en la GPU, pero genera más despacio que Qwen4.

| Prueba | Leer prompt | Generar |
|---|---|---|
| Generación libre (cuento, código, explicación) | — | 75-109 tok/s |
| Prompt de ~10.7k | ~5100 tok/s | ~137 tok/s |
| Prompt de ~31k | ~4600 tok/s | ~107 tok/s |
| Prompt de ~200k (`--context 256k`) | 96 s (~2100 tok/s) | ~76 tok/s, encuentra un dato escondido en el medio |

IQ3_XXS es la variante que Strata recomienda para 16 GB. Probado sin ganancia: `draft-k` 4 y 8 (tokens que propone el borrador por paso); el valor por defecto, 15, iguala o supera a ambos en código y edición de ficheros.

**Imágenes, lentas:** ~48 s una de 1024×768, ~27 s a 672 px de ancho, ~7 s a 224 px; mientras tanto no responde a nada más. El lector (`LOCAL_LLM_VISION=gpu`) no cabe entero en los 16 GB y una parte corre en la CPU. Con `cpu` una sola imagen no había terminado tras 4 minutos y cancelar la petición no la para. Por eso `compose.yml` fija también `GLIMMER_DISABLE_IQ_REPACK=1`: quita una copia de 1.3 GB que apenas daba velocidad (≤4 %) y deja ese hueco al lector. Para trabajar con muchas imágenes, mejor Qwen4 (3.5 s la misma imagen, respuesta incluida). El aviso `Pictures could not be switched on` del log de Strata es falso: las imágenes funcionan.

## Requisitos

- GPU NVIDIA RTX 20 o superior con driver **580 o más nuevo** (probado: RTX 5070 Ti 16 GB, driver 610).
- Docker con soporte GPU: Docker Desktop + WSL2, o Docker Engine + [`nvidia-container-toolkit`](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html).
- RAM: con el modelo cargado Strata usa ~28 GB (expertos fijados en RAM + tabla engram + lector de imágenes). 48 GB para WSL bastan. Con 31 GB también carga a 128k, pero usa ~1 GB de swap; Muse-Glimmer usa mucha menos RAM (~4 GB).
- Disco: ~68 GB con Qwen4 (volumen `strata-data` ~58 GB + imágenes ~10 GB); Muse-Glimmer añade ~16 GB.
- Opcional: VS Code + extensión Dev Containers.

## Uso desde terminal (host)

```bash
./local-llm.sh --start     # construye la imagen de pi (caché) y arranca Strata + pi
./local-llm.sh pi          # abre pi (arranca todo si hace falta)
./local-llm.sh shell       # terminal bash en el contenedor de pi (ídem)
./local-llm.sh --status    # contenedores, modelo cargado o dormido, CPU/RAM
./local-llm.sh --logs      # log de Strata (descarga, preparación, carga)
./local-llm.sh --restart
./local-llm.sh --stop      # elimina los contenedores; modelo y sesiones se conservan
./local-llm.sh --cleanup   # elimina contenedores y, si confirmas, volúmenes e imágenes
./local-llm.sh --context 256k   # contexto máximo: 128k (por defecto) o 256k; recarga el modelo
./local-llm.sh --model glimmer  # modelo: qwen4 (por defecto) o glimmer; lo descarga la primera vez
```

**Primera vez:** imagen de pi + SearXNG ~2 min, imagen de Strata (~4 GB de descarga), descarga del modelo ~37 GB y preparación (~24 GB de vista del modelo para el motor, unos minutos). Sigue el progreso con `--logs`. Después, cada arranque tarda ~30-60 s.

API en `http://127.0.0.1:9931/v1` (solo localhost); otro puerto: `LOCAL_LLM_PORT=9932 ./local-llm.sh --start`. La API exige clave: está en `.devcontainer/strata.key` (se genera sola, fuera de git).

Un contenedor `local-llm-dev` de la versión anterior (con llama.cpp) bloquea el nombre: `--start` avisa y ofrece eliminarlo; las sesiones de pi se conservan.

## Uso desde VS Code

Abrir la carpeta desde WSL (`code .` en la terminal de WSL) y `F1` → **Dev Containers: Reopen in Container**. VS Code arranca los dos contenedores del mismo proyecto Compose (`local-llm`) que usa `local-llm.sh`, así que nunca hay dos Strata a la vez. Si los arrancó `local-llm.sh`, VS Code los recrea con su configuración (Strata recarga el modelo, ~1 min); al revés, `./local-llm.sh pi` entra en los de VS Code sin tocarlos. En la terminal integrada (`` Ctrl+` ``): `pi`. Tras cambiar algo en `.devcontainer/`: **Dev Containers: Rebuild Container**.

Al cerrar VS Code se paran los dos contenedores (libera GPU y RAM).

El repo se monta en `/workspaces/local-llm`: lo que se cree ahí queda en tu equipo. Las sesiones de pi (`~/.pi/agent/sessions`) van al volumen `llm-pi`; el resto de la configuración de pi sale de `.devcontainer/` en cada imagen.

## Memoria

- **Reposo:** tras 5 min sin peticiones Strata descarga el modelo (`idle-unload=300` en `compose.yml`): libera la VRAM y los ~27 GB de RAM. La siguiente petición lo recarga en ~15 s. Los contenedores no se paran solos: `--stop` cuando no se usen.
- **VRAM:** al cargar, Strata reparte la VRAM libre en ese momento (deja ~0.8 GB de margen). Si Windows ocupa luego más VRAM (navegador, vídeo, más monitores), puede desbordar a la RAM del sistema sin error y la velocidad cae mucho. Solución: `./local-llm.sh --restart` (recalcula). Conectar el monitor a la gráfica integrada deja toda la VRAM de la tarjeta para el modelo.
- **RAM en Windows:** WSL guarda en caché los ficheros leídos y `vmmemWSL` no la devuelve enseguida. Con `autoMemoryReclaim=dropCache` en `%UserProfile%\.wslconfig` (sección `[experimental]`) la suelta cuando la CPU queda ociosa; aplicar con `wsl --shutdown`. Si se vació, la recarga tarda algo más (relee de disco).

## pi

pi solo ve el modelo elegido con `--model` (`dev-start.sh` lo ajusta al arrancar). Lo que sigue describe Qwen4; lo propio de Muse-Glimmer está en la tabla de razonamiento y en [Rendimiento](#muse-glimmer-15-30b).

Modelo `qwen4-35b-a3b-ud-q4_k_xl`: MoE 35B con 3B activos por token, KV int8, un solo hilo de conversación (`PARALLEL=1`) para que toda la VRAM vaya a la caché de expertos.

**Contexto:** 128k por defecto; 256k con `./local-llm.sh --context 256k` (vuelta: `--context 128k`). La elección se guarda en `.devcontainer/.env` (fuera de git), que Compose lee también desde VS Code; Strata recibe `CONTEXT` y el contenedor de pi ajusta su `contextWindow` al arrancar. Medido:

| | 128k | 256k |
|---|---|---|
| Caché de expertos en VRAM | 8.9 GB | 8.75 GB |
| RAM de Strata con el modelo cargado | ~28 GB | ~29 GB (~30 con 200k de conversación) |
| Generación libre | 173-222 tok/s | 171-214 tok/s |
| Prompt de 206k tokens | — | leído en 30 s (6785 tok/s), genera a 180 tok/s y encuentra un dato escondido en el medio |

El modelo admite hasta 1M, pero con más contexto el modelo pierde detalle, releer el prompt tarda más y la memoria de la conversación que no cabe en VRAM se reserva en RAM (1M: ~10 GB). Para pi, 128k sobra casi siempre (cuando se llena, pi resume la conversación); 256k para tareas largas en las que pi compacte a menudo y pierda el hilo. Con 256k y conversaciones muy largas el margen de VRAM baja a ~0.4 GB.

**Imágenes:** el modelo las lee (`VISION=cpu`). El lector (`mmproj-BF16`, 0.9 GB) corre en la CPU, así que no quita VRAM a la caché de expertos ni baja la velocidad de texto; una imagen de 1024×768 son ~330 tokens y se lee en ~0.5 s. En pi basta con nombrar el fichero (`Mira captura.png y dime qué falla`): la herramienta `read` se la pasa al modelo. `VISION=gpu` lo pondría en la GPU a costa de caché de expertos (no medido).

**Capacidades** (comprobado con Strata 0.2.29 y pi 1.8):

| Capacidad | Qwen4 35B-A3B | Strata | pi | Aquí |
|---|---|---|---|---|
| Texto, herramientas | sí | sí | sí | ✅ |
| Niveles de razonamiento | `off`/`low`/`high`/`xhigh` | sí | sí (`Shift+Tab`) | ✅ |
| Imágenes | sí | sí (lector en CPU o GPU) | sí (`read` de un fichero de imagen) | ✅ |
| Vídeo | sí (según su ficha, con vLLM o transformers) | no: descarta el `video_url` sin error | no (solo texto e imagen) | ❌ — alternativa: extraer fotogramas (`ffmpeg -vf fps=1`) y pasarlos como imágenes; sin movimiento ni audio |

| Acción | Cómo |
|---|---|
| Buscar en internet | Pedirlo en el prompt: el modelo usa la herramienta `web_search` |
| Nivel de razonamiento | `Shift+Tab`. Niveles de Qwen4: `off` (no razona), `low`, `high`, `xhigh` (`minimal` = `low`, `medium` = `high`, `max` = `xhigh`). Qwen4 razona poco incluso en `xhigh`. Niveles de Muse-Glimmer: `low`, `medium`, `high`, `xhigh`; no puede dejar de razonar, así que pi no ofrece `off` |
| Salir | `Ctrl+C` dos veces |

`preserve_thinking` (conservar el razonamiento de turnos anteriores) viene activado en la plantilla de Qwen4 y se deja así (recomendación de Qwen para tareas agénticas largas); gasta contexto más rápido.

### Búsqueda web (SearXNG)

pi puede buscar en internet con la herramienta `web_search`, sin claves de API ni cuotas:

```
pi ──web_search──▶ @oresk/pi-searxng ──HTTP──▶ SearXNG (127.0.0.1:8888) ──▶ Google, Brave, DuckDuckGo…
```

- [SearXNG](https://docs.searxng.org/) es un metabuscador de código abierto. Corre dentro de `local-llm-dev`, escucha solo en `127.0.0.1:8888` (no se publica al host) y consulta los buscadores desde tu IP, combinando resultados.
- La extensión [`@oresk/pi-searxng`](https://www.npmjs.com/package/@oresk/pi-searxng) (MIT, un fichero, sin dependencias) registra `web_search` en pi y llama a SearXNG vía `SEARXNG_URL`.
- Privacidad: solo salen a internet las consultas de búsqueda; la conversación y el código siguen en local.
- Por qué no `pi-web-search`: delega en la búsqueda nativa del proveedor del modelo (Gemini, OpenAI…); un servidor local no la tiene.

**Uso:** pedirlo en el prompt, p. ej. `Busca en internet la última versión de Strata y resume sus cambios.` El modelo puede filtrar por categoría (`general`, `it`, `science`, `news`, `repos`…), idioma, fecha o motor. Revisa las fuentes citadas.

**Comprobar / solucionar** (`./local-llm.sh shell`):

```bash
curl -s "$SEARXNG_URL/search?q=test&format=json" | head -c 300   # debe devolver JSON con "results"
tail /tmp/searxng.log
# Si no responde (no hay reinicio automático), relanzarlo:
cd /opt/searxng/src && nohup /opt/searxng/venv/bin/python -m searx.webapp > /tmp/searxng.log 2>&1 &
```

`unresponsive_engines` con `CAPTCHA` o `too many requests` es normal: SearXNG usa los demás buscadores. Si uno falla siempre, desactivarlo en `.devcontainer/searxng-settings.yml` ([engines](https://docs.searxng.org/admin/settings/settings_engines.html)). En el log, `torch: can't register engine` y `missing config file: limiter.toml` son avisos inofensivos.

## Usar la API desde otras apps

Desde el host: base URL `http://127.0.0.1:9931/v1` (compatible OpenAI) o `http://127.0.0.1:9931` (compatible Anthropic, p. ej. Claude Code), clave = contenido de `.devcontainer/strata.key`, modelo `qwen4-35b-a3b-ud-q4_k_xl` o `glimmer-gsq-rco-iq3_xxs` (el que esté cargado).

```bash
curl http://127.0.0.1:9931/v1/chat/completions -H "Authorization: Bearer $(cat .devcontainer/strata.key)" \
  -H 'Content-Type: application/json' \
  -d '{"messages":[{"role":"user","content":"hola"}],"reasoning_effort":"off"}'
```

`docker exec local-llm-strata strata connect` lista la configuración para OpenCode, Codex CLI, Claude Code y otras.

## Comprobar el servidor

Si pi muestra `Connection error`:

```bash
./local-llm.sh --status                          # ¿contenedores arriba? ¿modelo cargado, dormido o preparándose?
./local-llm.sh --logs                            # qué está haciendo Strata
curl -s http://127.0.0.1:9931/health             # "loaded": true / false (dormido: la próxima petición lo carga)
docker exec -it local-llm-strata strata monitor  # velocidad, memoria y peticiones en directo
```

## Configuración

| Qué | Dónde |
|---|---|
| Versión de Strata | `image:` del servicio `strata` en `.devcontainer/compose.yml` (etiqueta `<versión>-cuda13`, [releases](https://github.com/Niko1221/Strata/releases)) |
| Contexto máximo | `./local-llm.sh --context 128k\|256k` → `.devcontainer/.env` (`LOCAL_LLM_CONTEXT`) |
| Modelo | `./local-llm.sh --model qwen4\|glimmer` → `.devcontainer/.env` (`LOCAL_LLM_FAMILY`, `LOCAL_LLM_BUILD`, `LOCAL_LLM_VISION`) |
| Hilos, borrador, reposo, ajustes del motor | `environment:` del servicio `strata` (`PARALLEL`, `DRAFTING`, `STRATA_SET`…; todas las variables en la [guía Docker de Strata](https://github.com/Niko1221/Strata/blob/main/docs/DOCKER.md#settings)) |
| Modelos de pi | `.devcontainer/pi-models.json` → `~/.pi/agent/models.json` |
| Ajustes iniciales de pi (el modelo lo pone `dev-start.sh`) | `.devcontainer/pi-settings.json` → `~/.pi/agent/settings.json` |
| SearXNG (motores, puerto) | `.devcontainer/searxng-settings.yml`; versión: `ARG SEARXNG_REF` en el `Dockerfile` |
| Extensiones de pi | `RUN pi install …` en el `Dockerfile` |

Aplicar cambios: `./local-llm.sh --start` (Compose recrea lo que cambió; la imagen de pi se reconstruye con caché) o **Rebuild Container** en VS Code. Strata guarda sus elecciones en el volumen: cambiar una variable y arrancar de nuevo basta. Excepción: **quitar** un ajuste de `STRATA_SET` no lo borra, sigue guardado. Para borrarlo, elimina el preset del modelo (se regenera desde `compose.yml`) y reinicia: `docker exec local-llm-strata rm /data/config/strata/launch-presets/glimmer.json` y `./local-llm.sh --restart`.

**Volúmenes:** `strata-data` (Muse-Glimmer ~16 GB; Qwen4 ~58 GB: GGUF 36 GB + vista preparada 24 GB + capa MTP 0.9 GB + pack del motor 0.8 GB + lector de imágenes 0.9 GB) y `llm-pi` (sesiones de pi).

**No probado aún:** `LOOP=on` (segunda pasada recurrente de Qwen4).

## Recursos

- [Strata](https://github.com/Niko1221/Strata) ([Qwen4 en Strata](https://github.com/Niko1221/Strata/blob/main/docs/QWEN4_35B.md)) · [pi](https://pi.dev) · [Qwen4 35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B) · [GGUF de Unsloth](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF) · [Muse-Glimmer GSQ-RCO](https://huggingface.co/ISTA-DASLab/Muse-Glimmer-1.5-30B-GSQ-RCO-GGUF) · [SearXNG](https://docs.searxng.org/) · [@oresk/pi-searxng](https://www.npmjs.com/package/@oresk/pi-searxng)
