#!/usr/bin/env bash
# local-llm - gestiona el contenedor LLM (llama.cpp + pi) desde terminal.
#
# VS Code (devcontainer.json) y este script usan el MISMO contenedor (--name local-llm-dev):
# una sola GPU, un solo llama-server, un solo puerto. Si uno ya lo arrancó, el otro lo reutiliza.
set -euo pipefail

REPO="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
NAME=local-llm-dev
IMAGE=local-llm-dev
VOLUME=llm-models
PI_VOLUME=llm-pi                      # sesiones de pi (~/.pi/agent/sessions)
WORKDIR=/workspaces/local-llm         # repo montado aquí, igual que VS Code
PORT=${LOCAL_LLM_PORT:-9931}
SD_PORT=${LOCAL_SD_PORT:-7860}

exists()  { docker container inspect "$NAME" &>/dev/null; }
running() { [[ "$(docker container inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null)" == true ]]; }
origin()  { [[ -n "$(docker container inspect -f '{{index .Config.Labels "devcontainer.local_folder"}}' "$NAME" 2>/dev/null)" ]] && echo "VS Code" || echo "terminal"; }
ask()     { read -r -p "$1 (y/n): " a; [[ "$a" =~ ^[Yy]$ ]]; }
mounted() { docker container inspect -f '{{range .Mounts}}{{println .Destination}}{{end}}' "$NAME" 2>/dev/null | grep -qx "$WORKDIR"; }
# Docker no añade montajes a un contenedor existente: si es antiguo (sin repo montado), ofrecer recrearlo.
check_mount() {
    exists && ! mounted || return 0
    echo "⚠️  '$NAME' se creó sin montar el repo en $WORKDIR."
    if ask "¿Recrearlo ahora? (modelos conservados; se pierden las sesiones de pi de este contenedor)"; then
        docker rm -f "$NAME" >/dev/null
    fi
}
# exec en el repo montado (si el contenedor es antiguo, en el home).
enter() { running || start; docker exec -it $(mounted && echo -w "$WORKDIR") "$NAME" "$@"; }

show_help() {
    cat <<EOF
Uso: local-llm <opción>

  --start    Construir imagen (con caché), arrancar contenedor y descargar modelos que falten
  --stop     Detener y eliminar el contenedor (los modelos se conservan en el volumen)
  --restart  Reiniciar el contenedor
  --status   Estado del contenedor, puerto y modelos
  --logs     Seguir el log de llama-server (--logs sd: el de sd-server)
  --cleanup  Eliminar contenedor y, si confirmas, volumen e imagen
  pi         Abrir pi dentro del contenedor (lo arranca si hace falta)
  shell      Abrir una terminal bash dentro del contenedor (lo arranca si hace falta)

Puertos del host: API 9931 (LOCAL_LLM_PORT), imágenes 7860 (LOCAL_SD_PORT). Ej.: LOCAL_LLM_PORT=9932 local-llm --start
EOF
}

start() {
    command -v docker >/dev/null || { echo "❌ Docker no está en PATH"; exit 1; }
    check_mount
    if running; then
        echo "✅ '$NAME' ya está corriendo (arrancado desde $(origin))"
        return
    fi
    if exists; then
        # Contenedor parado (p. ej. VS Code al cerrarse): se reutiliza tal cual.
        echo "▶️  Arrancando contenedor existente '$NAME' ($(origin))..."
        docker start "$NAME" >/dev/null
    else
        echo "📦 Construyendo imagen (rápido si no hay cambios)..."
        docker build -t "$IMAGE" -f "$REPO/.devcontainer/Dockerfile" "$REPO"
        docker volume create "$VOLUME" >/dev/null
        echo "🚀 Creando contenedor '$NAME' (localhost:$PORT → 9931, localhost:$SD_PORT → 7860)..."
        # llama-server escucha siempre en 9931 dentro del contenedor; solo cambia el puerto del host.
        docker run -d --init --name "$NAME" --gpus all \
            -v "$VOLUME":/models -v "$PI_VOLUME":/home/oceanos/.pi/agent/sessions \
            -v "$REPO":"$WORKDIR" -w "$WORKDIR" -p "127.0.0.1:$PORT:9931" -p "127.0.0.1:$SD_PORT:7860" \
            -e HF_TOKEN="${HF_TOKEN:-}" "$IMAGE" >/dev/null || {
            docker rm "$NAME" &>/dev/null || true
            echo "❌ No se pudo arrancar. ¿Puerto $PORT o $SD_PORT ocupado? Prueba: LOCAL_LLM_PORT=9932 LOCAL_SD_PORT=7861 local-llm --start"
            exit 1
        }
    fi
    echo "⬇️  Comprobando modelos..."
    docker exec "$NAME" download-models.sh
    echo "✅ Listo. pi: local-llm pi · API: $(docker port "$NAME" 9931 2>/dev/null || echo 'sin publicar (VS Code la reenvía)')"
    echo "🎨 Imágenes (Web UI): http://$(docker port "$NAME" 7860 2>/dev/null || echo 'localhost:7860 (VS Code la reenvía)')"
}

stop() {
    exists || { echo "⚠️  '$NAME' no existe"; return; }
    docker rm -f "$NAME" >/dev/null
    echo "✅ Contenedor eliminado. Modelos conservados en el volumen '$VOLUME'."
}

status() {
    if running; then
        echo "🟢 '$NAME' corriendo (arrancado desde $(origin))"
        echo "   API host: $(docker port "$NAME" 9931 2>/dev/null || echo 'sin publicar (VS Code la reenvía)')"
        echo "   Imágenes: $(docker port "$NAME" 7860 2>/dev/null || echo 'sin publicar (VS Code la reenvía)')"
        docker stats --no-stream --format '   CPU {{.CPUPerc}} · RAM {{.MemUsage}}' "$NAME"
        docker exec "$NAME" sh -c 'find /models -type f \( -name "*.gguf" -o -name "*.safetensors" \) -exec ls -lh {} + | awk "{print \"   \" \$5, \$9}"; du -sh /models | sed "s/^/   total /"'
    elif exists; then
        echo "⏸️  '$NAME' detenido (creado desde $(origin))"
    else
        echo "🔴 '$NAME' no existe"
    fi
    docker volume inspect "$VOLUME" &>/dev/null && echo "💾 Volumen '$VOLUME': existe" || echo "💾 Volumen '$VOLUME': no existe"
}

logs() {
    running || { echo "⚠️  '$NAME' no está corriendo"; exit 1; }
    docker exec "$NAME" tail -n 50 -f "/tmp/${1:-llama}-server.log"
}

cleanup() {
    stop
    if docker volume inspect "$VOLUME" &>/dev/null && ask "¿Eliminar volumen '$VOLUME' y borrar modelos?"; then
        docker volume rm "$VOLUME" >/dev/null && echo "✅ Volumen eliminado"
    fi
    if docker volume inspect "$PI_VOLUME" &>/dev/null && ask "¿Eliminar volumen '$PI_VOLUME' (sesiones de pi)?"; then
        docker volume rm "$PI_VOLUME" >/dev/null && echo "✅ Volumen eliminado"
    fi
    if docker image inspect "$IMAGE" &>/dev/null && ask "¿Eliminar imagen '$IMAGE' (~4 GB, recompilar tarda 10-20 min)?"; then
        docker rmi "$IMAGE" >/dev/null && echo "✅ Imagen eliminada"
    fi
}

case "${1:-}" in
    --start)   start ;;
    --stop)    stop ;;
    --restart) running && docker restart "$NAME" >/dev/null && echo "✅ Reiniciado" || start ;;
    --status)  status ;;
    --logs)    logs "${2:-}" ;;
    --cleanup) cleanup ;;
    pi)        check_mount; enter pi ;;
    shell)     check_mount; enter bash ;;
    --help|-h) show_help ;;
    *)         show_help; exit 1 ;;
esac
