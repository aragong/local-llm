# Contenedor de trabajo: pi + SearXNG. Sin GPU: el modelo lo sirve el contenedor de Strata (compose.yml).
FROM ubuntu:24.04

RUN apt-get update && apt-get install -y --no-install-recommends \
        curl ca-certificates git sudo python3 python3-venv \
    && curl -fsSL https://deb.nodesource.com/setup_22.x | bash - \
    && apt-get install -y --no-install-recommends nodejs \
    && rm -rf /var/lib/apt/lists/*

RUN npm install -g --ignore-scripts @earendil-works/pi-coding-agent

# SearXNG (metabuscador local, sin claves) para la herramienta web_search de pi.
ARG SEARXNG_REF=57ff753ad416b7bf27e59d72ae8c7cac93b56be4
RUN git init -q /opt/searxng/src && cd /opt/searxng/src \
    && git fetch -q --depth 1 https://github.com/searxng/searxng ${SEARXNG_REF} && git checkout -q FETCH_HEAD \
    && python3 -m venv /opt/searxng/venv \
    && /opt/searxng/venv/bin/pip install --no-cache-dir -q -r requirements.txt
COPY .devcontainer/searxng-settings.yml /etc/searxng/settings.yml
ENV SEARXNG_SETTINGS_PATH=/etc/searxng/settings.yml \
    SEARXNG_URL=http://127.0.0.1:8888

# ubuntu:24.04 trae usuario "ubuntu" con UID 1000; lo reemplazamos por oceanos
RUN userdel -r ubuntu \
    && useradd -m -s /bin/bash -u 1000 oceanos \
    && echo "oceanos ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/oceanos

COPY --chown=oceanos:oceanos .devcontainer/pi-models.json /home/oceanos/.pi/agent/models.json
COPY --chown=oceanos:oceanos .devcontainer/pi-settings.json /home/oceanos/.pi/agent/settings.json

USER oceanos
WORKDIR /home/oceanos
RUN pi install npm:@oresk/pi-searxng@0.2.2
# Punto de montaje del volumen llm-pi: creado aquí para que el volumen nazca con dueño oceanos.
RUN mkdir -p /home/oceanos/.pi/agent/sessions

# SearXNG en segundo plano; el contenedor sigue vivo aunque caiga (no depende de sesiones exec de VS Code).
# ponytail: sin reinicio automático de SearXNG; relanzarlo a mano (ver README).
CMD ["sh", "-c", "cd /opt/searxng/src && /opt/searxng/venv/bin/python -m searx.webapp > /tmp/searxng.log 2>&1 & exec sleep infinity"]
