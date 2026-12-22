#!/bin/sh
# Arranque del contenedor de pi: ajusta pi al modelo y contexto de Strata y deja SearXNG en segundo plano.
# El contenedor sigue vivo aunque SearXNG caiga (no depende de sesiones exec de VS Code).
# ponytail: sin reinicio automático de SearXNG; relanzarlo a mano (ver README).
case "${LOCAL_LLM_CONTEXT:-128k}" in
  256k) window=262144 ;;
  *)    window=131072 ;;
esac
# pi solo ve el modelo que Strata tiene cargado: si pidiera el otro, Strata podría responder con el cargado sin avisar.
node - "$window" "${LOCAL_LLM_FAMILY:-qwen4-35b-a3b}" <<'JS'
const fs = require('fs'), dir = process.env.HOME + '/.pi/agent/', [, , window, family] = process.argv;
const edit = (file, change) => { const j = JSON.parse(fs.readFileSync(dir + file)); change(j); fs.writeFileSync(dir + file, JSON.stringify(j, null, 2)); };
let id;
edit('models.json', j => {
  const p = j.providers.strata;
  p.models = p.models.filter(m => m.id.startsWith(family + '-'));
  if (p.models.length !== 1) throw new Error(`pi-models.json: se esperaba un modelo de ${family}, hay ${p.models.length}`);
  p.models[0].contextWindow = Number(window);
  id = p.models[0].id;
});
edit('settings.json', j => { j.defaultModel = id; });
JS
cd /opt/searxng/src && /opt/searxng/venv/bin/python -m searx.webapp > /tmp/searxng.log 2>&1 &
exec sleep infinity
