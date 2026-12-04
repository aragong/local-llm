# local-llm

Contenedor con [llama.cpp](https://github.com/ggml-org/llama.cpp) (compilado con CUDA para Blackwell / RTX 50xx) + [pi](https://pi.dev), búsqueda web local con [SearXNG](https://docs.searxng.org/), dedicado a un único modelo local que usa toda la GPU, la RAM y la CPU:

| Modelo | Fichero | Tamaño |
|---|---|---|
| Qwen4 35B-A3B UD-Q4_K_XL (texto, pi, por defecto) | `unsloth/Qwen4-35B-A3B-GGUF` / `UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-0000{1,2}-of-00002.gguf` (en `/models/qwen4/`) | ~36.2 GB |

`llama-server` corre en modo router (`--models-preset`) con un solo preset en `models.ini`; la configuración está pensada para que Qwen4 no comparta recursos con nada.

Usuario del contenedor: `oceanos`. Los modelos viven en el volumen Docker `llm-models` y sobreviven a parar/borrar el contenedor.

Como en un devcontainer, la carpeta del repo se monta en `/workspaces/local-llm` (VS Code y `local-llm.sh` usan la misma ruta) y `pi`/`shell` entran ahí: lo que se cree en esa carpeta queda en tu equipo. Las sesiones de pi (`~/.pi/agent/sessions`) van al volumen `llm-pi` y sobreviven a recrear el contenedor; el resto de la configuración de pi sale de `.devcontainer/` en cada imagen. Un contenedor creado antes de este cambio no tiene el montaje: `--start`, `pi` y `shell` avisan y ofrecen recrearlo.

## Requisitos

- GPU NVIDIA (probado: RTX 5070 Ti 16 GB) con driver reciente.
- Docker con soporte GPU (Docker Desktop + WSL2, o Docker Engine + `nvidia-container-toolkit`).
- Opcional: VS Code + extensión Dev Containers.

## Una sola instancia: VS Code y terminal comparten contenedor

VS Code (`devcontainer.json`) y `local-llm.sh` usan el **mismo** contenedor, `local-llm-dev`. Con 16 GB de VRAM no conviene tener dos `llama-server` con modelo cargado, así que no hay instancias independientes:

- Arrancado desde VS Code → `./local-llm.sh pi` desde una terminal del host entra en ese mismo contenedor.
- Arrancado desde terminal → en VS Code usar `F1` → **Dev Containers: Attach to Running Container** → `local-llm-dev`.
  (**Reopen in Container** fallaría con "name already in use"; antes `./local-llm.sh --stop`.)
- La terminal integrada de VS Code ya está *dentro* del contenedor: ahí se usa `pi` directamente, no `local-llm.sh`.

## Uso desde terminal (host)

```bash
./local-llm.sh --start     # construye imagen (caché), arranca, descarga modelos que falten
./local-llm.sh pi          # abre pi dentro del contenedor (lo arranca si hace falta)
./local-llm.sh shell       # abre una terminal bash dentro del contenedor (ídem)
./local-llm.sh --status    # estado, origen (VS Code/terminal), puerto, modelos
./local-llm.sh --restart
./local-llm.sh --stop      # elimina el contenedor; los modelos se conservan
./local-llm.sh --cleanup   # elimina contenedor y, si confirmas, volumen e imagen
```

Primera vez: compilar llama.cpp ~10-20 min + instalar SearXNG ~1 min + descargar ~36 GB. API en `http://localhost:9931` (solo localhost); otro puerto: `LOCAL_LLM_PORT=9932 ./local-llm.sh --start`.

El contenedor **no se para solo**, pero el modelo de texto sí libera la VRAM tras 5 min sin peticiones (`sleep-idle-seconds` en `models.ini`); la siguiente petición lo recarga (~3 s; ~13 s si WSL ya vació su caché de ficheros). Párelo con `--stop` cuando no lo use.

**RAM en Windows:** WSL guarda en caché los ficheros leídos (los modelos: ~30 GB) y `vmmemWSL` no la devuelve a Windows enseguida. Con `autoMemoryReclaim=dropCache` en `%UserProfile%\.wslconfig` (sección `[experimental]`) la suelta en cuanto la CPU queda ociosa; aplicar con `wsl --shutdown`.

## Uso desde VS Code

`F1` → **Dev Containers: Reopen in Container**. Tras cambiar algo en `.devcontainer/`: **Dev Containers: Rebuild Container**.
En la terminal integrada (`` Ctrl+` ``): `pi`.

## pi

Modelo:

- `qwen4-35b-a3b`: MoE 35B con 3B activos por token, contexto 128k (KV q8_0, solo 1.8 GB). Pesos 24.7 GB + engram 11.5 GB (tabla n-gram que llama.cpp lee de disco o de la caché de RAM bajo demanda; nunca va a la GPU). Todos los expertos viven en RAM (fijados con `mlock` mientras el modelo está cargado) y `moe-cache-mib` guarda en GPU una caché de 7.5 GB con los más usados. Lotes de 2048 tokens (`ubatch-size`) para leer prompts largos rápido. Medido repitiendo una sesión real de pi: **~810 tok/s leyendo prompt y ~58 tok/s generando** (~62-64 con contexto vacío). El GB de VRAM de los lotes grandes sale de la caché: con caché 8.5 GB y lotes de 512 generaría ~63 pero leería prompts a ~430 tok/s; en la sesión medida (~24k tokens leídos, ~10k generados) la config actual es ~6 % más rápida en total, y lo sería menos en sesiones dominadas por respuestas largas. Las dos cosas a la vez (8.5 GB + lotes 2048) llevan llama.cpp a ~15 GB y Windows (0.6-1.9 GB según el momento) desbordaría la VRAM: es silencioso y hunde la velocidad a ~20 tok/s; si pasa, bajar `moe-cache-mib`. MTP, n-gramas, más hilos y KV f16 se probaron sin ganancia (detalle en `models.ini`). `threads = 6` es obligatorio: con el defecto (16 hilos, incluidos los E-cores del i5) un MoE cae a ~17 tok/s.

`preserve_thinking` (conservar el razonamiento de turnos anteriores) viene activado por defecto en la plantilla de Qwen4 y se deja así (recomendación de Qwen para tareas agénticas largas). Con Qwen3.6 se midió que llenaba el contexto ~4× más rápido; si pasa lo mismo, desactivarlo con `chat-template-kwargs = {"preserve_thinking": false}` en su sección de `models.ini`.

| Acción | Cómo |
|---|---|
| Buscar en internet | Pedirlo en el prompt: el modelo usa la herramienta `web_search` |
| Nivel de razonamiento | `Shift+Tab`. Qwen4: niveles propios `off`/`low`/`high`/`xhigh` (`minimal` = `low`, `medium` = `high`); razona poco incluso en `high`. `max` = `xhigh`. |
| Salir | `Ctrl+C` dos veces |

### Búsqueda web (SearXNG)

pi puede buscar en internet con la herramienta `web_search`, sin claves de API ni cuotas y sin salir del contenedor:

```
pi ──web_search──▶ @oresk/pi-searxng ──HTTP──▶ SearXNG (127.0.0.1:8888) ──▶ Google, Brave, DuckDuckGo…
```

- [SearXNG](https://docs.searxng.org/) es un metabuscador de código abierto. Arranca junto a `llama-server` dentro de `local-llm-dev`, escucha solo en `127.0.0.1:8888` (no se publica al host) y consulta los buscadores desde tu IP, combinando resultados.
- La extensión [`@oresk/pi-searxng`](https://www.npmjs.com/package/@oresk/pi-searxng) (MIT, un fichero, sin dependencias) registra `web_search` en pi y llama a SearXNG vía `SEARXNG_URL`.
- Privacidad: solo salen a internet las consultas de búsqueda; la conversación y el código siguen en local.

**Por qué SearXNG y no `pi-web-search`:** ese paquete delega en la búsqueda nativa del proveedor del modelo (Gemini, OpenAI, Anthropic…). Con llama.cpp (o vLLM, Ollama local…) no hay búsqueda nativa: necesitaría un modelo en la nube con clave. SearXNG es la única opción 100 % local.

**Uso:** pedirlo en el prompt. Ejemplos:

```
Busca en internet la última versión de llama.cpp y resume sus cambios.
Busca en la categoría science artículos recientes sobre turbulencia en flujos costeros.
```

El modelo puede filtrar por categoría (`general`, `it`, `science`, `news`, `repos`…), idioma, fecha o motor concreto. Revisa las fuentes citadas: un modelo local puede elegir resultados poco fiables.

**Comprobar / solucionar** (dentro del contenedor):

```bash
curl -s "$SEARXNG_URL/search?q=test&format=json" | head -c 300   # debe devolver JSON con "results"
tail /tmp/searxng.log
# Si no responde (no hay reinicio automático), relanzarlo:
cd /opt/searxng/src && nohup /opt/searxng/venv/bin/python -m searx.webapp > /tmp/searxng.log 2>&1 &
```

- `unresponsive_engines` con `CAPTCHA` o `too many requests` es normal: algunos buscadores bloquean peticiones automáticas y SearXNG usa los demás. Si uno falla siempre, desactivarlo en `.devcontainer/searxng-settings.yml` (ver [engines](https://docs.searxng.org/admin/settings/settings_engines.html)).
- En el log, `torch: can't register engine` y `missing config file: limiter.toml` son avisos inofensivos.

**Actualizar SearXNG:** cambiar `ARG SEARXNG_REF` en el `Dockerfile` por un commit reciente de [searxng/searxng](https://github.com/searxng/searxng/commits/master) y reconstruir. La extensión se actualiza cambiando la versión en `RUN pi install npm:@oresk/pi-searxng@…`.

## Comprobar el servidor

Si pi muestra `Connection error`, `llama-server` no corre. Dentro del contenedor:

```bash
nohup llama-server --models-preset /etc/llama/models.ini --models-max 1 --host 0.0.0.0 --port 9931 > /tmp/llama-server.log 2>&1 &
curl localhost:9931/models
curl localhost:9931/v1/chat/completions -H 'Content-Type: application/json' \
  -d '{"model":"qwen4-35b-a3b","messages":[{"role":"user","content":"hola"}]}'
```

## Configuración

| Qué | Dónde |
|---|---|
| Versión llama.cpp / arquitectura CUDA | `ARG LLAMA_CPP_TAG`, `CUDA_ARCH` en `.devcontainer/Dockerfile` |
| Contexto, capas GPU, KV cache, muestreo | `.devcontainer/models.ini` |
| Modelos de pi | `.devcontainer/pi-models.json` → `~/.pi/agent/models.json` |
| Modelo inicial de pi | `.devcontainer/pi-settings.json` → `~/.pi/agent/settings.json` |
| Lista de descargas | `.devcontainer/download-models.sh` |
| SearXNG (motores, puerto) | `.devcontainer/searxng-settings.yml`; versión: `ARG SEARXNG_REF` en el `Dockerfile` |
| Extensiones de pi | `RUN pi install …` en el `Dockerfile` |

Cambios en `.devcontainer/` van dentro de la imagen: aplicar con `./local-llm.sh --stop && ./local-llm.sh --start` (o **Rebuild Container** en VS Code).

`HF_TOKEN` del host se pasa al contenedor si existe (solo para repos con acceso restringido).

## Recursos

- [llama.cpp](https://github.com/ggml-org/llama.cpp) · [pi](https://pi.dev) · [Qwen4 35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B) · [SearXNG](https://docs.searxng.org/) · [@oresk/pi-searxng](https://www.npmjs.com/package/@oresk/pi-searxng)
