#!/bin/sh
# Arranque del contenedor de pi: ajusta el contextWindow de pi al contexto de Strata y deja SearXNG en segundo plano.
# El contenedor sigue vivo aunque SearXNG caiga (no depende de sesiones exec de VS Code).
# ponytail: sin reinicio automático de SearXNG; relanzarlo a mano (ver README).
case "${LOCAL_LLM_CONTEXT:-128k}" in
  256k) window=262144 ;;
  *)    window=131072 ;;
esac
sed -i "s/\"contextWindow\": [0-9]*/\"contextWindow\": $window/" "$HOME/.pi/agent/models.json"
cd /opt/searxng/src && /opt/searxng/venv/bin/python -m searx.webapp > /tmp/searxng.log 2>&1 &
exec sleep infinity
