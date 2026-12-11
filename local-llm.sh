#!/usr/bin/env bash
# local-llm - gestiona los contenedores (Strata + pi) desde terminal.
#
# VS Code (devcontainer.json) y este script usan el MISMO proyecto Compose (local-llm):
# local-llm-strata (motor, GPU) y local-llm-dev (pi + SearXNG). Si uno ya lo arrancó, el otro lo reutiliza.
set -euo pipefail

REPO="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
COMPOSE=(docker compose -f "$REPO/.devcontainer/compose.yml")
KEY="$REPO/.devcontainer/strata.key"
DEV=local-llm-dev
ENGINE=local-llm-strata
WORKDIR=/workspaces/local-llm
PORT=${LOCAL_LLM_PORT:-9931}
export LOCAL_LLM_PORT=$PORT
ENV_FILE="$REPO/.devcontainer/.env"     # LOCAL_LLM_CONTEXT; Compose lo lee solo (también desde VS Code)

running() { [[ "$(docker container inspect -f '{{.State.Running}}' "$1" 2>/dev/null)" == true ]]; }
ask()     { read -r -p "$1 (y/n): " a; [[ "$a" =~ ^[Yy]$ ]]; }
api()     { curl -s -m 5 "http://127.0.0.1:$PORT$1"; }

# local-llm-dev de la versión con llama.cpp (fuera de Compose) ocupa el nombre: hay que quitarlo.
check_old() {
    local project
    project=$(docker container inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$DEV" 2>/dev/null) || return 0
    [[ "$project" == local-llm ]] && return 0
    echo "⚠️  '$DEV' es de la versión anterior (llama.cpp)."
    if ask "¿Eliminarlo? (las sesiones de pi están en el volumen llm-pi y se conservan)"; then
        docker rm -f "$DEV" >/dev/null
    else
        echo "❌ Sin eliminarlo no se puede arrancar."; exit 1
    fi
}

show_help() {
    cat <<EOF
Uso: local-llm <opción>

  --start    Construir la imagen de pi (con caché) y arrancar Strata + pi
  --stop     Detener y eliminar los contenedores (modelo y sesiones se conservan en volúmenes)
  --restart  Reiniciar los contenedores
  --status   Estado de los contenedores y del modelo
  --logs     Seguir el log de Strata
  --cleanup  Eliminar contenedores y, si confirmas, volúmenes e imágenes
  --context 128k|256k  Fijar el contexto máximo (por defecto 128k) y aplicarlo
  pi         Abrir pi (arranca todo si hace falta)
  shell      Abrir una terminal bash en el contenedor de pi (ídem)

Puerto del host: API 9931 (LOCAL_LLM_PORT). Ej.: LOCAL_LLM_PORT=9932 local-llm --start
EOF
}

start() {
    command -v docker >/dev/null || { echo "❌ Docker no está en PATH"; exit 1; }
    check_old
    [[ -s "$KEY" ]] || (umask 077 && openssl rand -hex 24 > "$KEY")
    "${COMPOSE[@]}" up -d --build || {
        echo "❌ No se pudo arrancar. ¿Puerto $PORT ocupado? Prueba: LOCAL_LLM_PORT=9932 local-llm --start"; exit 1; }
    echo "✅ Arrancado. pi: local-llm pi · API: http://127.0.0.1:$PORT/v1 (clave en .devcontainer/strata.key)"
    api /health | grep -q '"status"' || echo "⏳ Strata está preparando el modelo (primera vez: descarga ~37 GB). Progreso: local-llm --logs"
}

stop() {
    "${COMPOSE[@]}" down
    echo "✅ Contenedores eliminados. Modelo (strata-data) y sesiones de pi (llm-pi) conservados."
}

status() {
    "${COMPOSE[@]}" ps --format 'table {{.Name}}\t{{.Status}}'
    if running "$ENGINE"; then
        local h; h=$(api /health)
        local ctx; ctx=$(grep -o '"max_context": *[0-9]*' <<<"$h" | grep -o '[0-9]*$' || true)
        [[ -n "$ctx" ]] && echo "📏 Contexto máximo: $ctx tokens"
        if [[ "$h" == *'"loaded": true'* ]]; then echo "🟢 Modelo cargado · API http://127.0.0.1:$PORT/v1"
        elif [[ -n "$h" ]]; then echo "💤 Modelo descargado de la GPU (sin uso); la próxima petición lo carga"
        else echo "⏳ Strata preparando o cargando el modelo (local-llm --logs)"; fi
        docker stats --no-stream --format '   {{.Name}}: CPU {{.CPUPerc}} · RAM {{.MemUsage}}' "$ENGINE" "$DEV" 2>/dev/null || true
    fi
}

context() {
    [[ "${1:-}" =~ ^(128k|256k)$ ]] || { echo "❌ Uso: local-llm --context 128k|256k"; exit 1; }
    echo "LOCAL_LLM_CONTEXT=$1" > "$ENV_FILE"
    echo "📏 Contexto: $1 (Strata recarga el modelo)"
    start
}

cleanup() {
    stop
    if docker volume inspect strata-data &>/dev/null && ask "¿Eliminar volumen 'strata-data' (modelo, ~58 GB; se vuelve a descargar)?"; then
        docker volume rm strata-data >/dev/null && echo "✅ Volumen eliminado"
    fi
    if docker volume inspect llm-pi &>/dev/null && ask "¿Eliminar volumen 'llm-pi' (sesiones de pi)?"; then
        docker volume rm llm-pi >/dev/null && echo "✅ Volumen eliminado"
    fi
    if ask "¿Eliminar imágenes (pi ~1 GB, Strata ~4 GB)?"; then
        docker rmi $("${COMPOSE[@]}" config --images) 2>/dev/null || true
        echo "✅ Imágenes eliminadas"
    fi
}

# pi falla con ECONNREFUSED si Strata aún descarga o carga el modelo: esperar a que la API responda.
wait_ready() {
    api /health | grep -q '"status"' && return
    echo "⏳ Esperando a Strata (primera vez: descarga ~37 GB y carga). Ctrl+C para salir."
    until api /health | grep -q '"status"'; do
        running "$ENGINE" || { echo; echo "❌ Strata se ha detenido. Mira: local-llm --logs"; exit 1; }
        printf '\r\033[K   %s' "$(docker logs --tail 1 "$ENGINE" 2>&1 | cut -c1-100)"
        sleep 5
    done
    echo
}

enter() {
    running "$DEV" && running "$ENGINE" || start
    if [[ "$1" == pi ]]; then wait_ready; fi
    docker exec -it -w "$WORKDIR" "$DEV" "$@"
}

case "${1:-}" in
    --start)   start ;;
    --stop)    stop ;;
    --restart) "${COMPOSE[@]}" restart && echo "✅ Reiniciado" ;;
    --status)  status ;;
    --logs)    docker logs -f --tail 50 "$ENGINE" ;;
    --cleanup) cleanup ;;
    --context) context "${2:-}" ;;
    pi)        enter pi ;;
    shell)     enter bash ;;
    --help|-h) show_help ;;
    *)         show_help; exit 1 ;;
esac
