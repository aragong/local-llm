#!/usr/bin/env bash
# Descarga los modelos a /models (volumen). Idempotente: salta los ya presentes, reanuda parciales.
# Formato: "<repo HF> <ruta en el repo> [subcarpeta destino]". Se guarda con el nombre base del fichero.
set -euo pipefail

DEST=${MODELS_DIR:-/models}
MODELS=(
  # Qwen4: dos ficheros (el 2º es el engram, tabla n-gram que se lee de disco/RAM bajo demanda). MTP incluido.
  "unsloth/Qwen4-35B-A3B-GGUF UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf qwen4"  # ~24.7 GB
  "unsloth/Qwen4-35B-A3B-GGUF UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-00002-of-00002.gguf qwen4"  # ~11.5 GB
)

auth=()
[[ -n "${HF_TOKEN:-}" ]] && auth=(-H "Authorization: Bearer ${HF_TOKEN}")

for entry in "${MODELS[@]}"; do
  read -r repo path subdir <<<"$entry"
  dir="$DEST${subdir:+/$subdir}"
  file="$dir/$(basename "$path")"
  if [[ -f "$file" ]]; then
    echo "ok   ${file#"$DEST"/}"
    continue
  fi
  echo "get  $repo/$path"
  mkdir -p "$dir"
  curl -fL --retry 3 -C - "${auth[@]}" -o "$file.part" \
    "https://huggingface.co/$repo/resolve/main/$path"
  mv "$file.part" "$file"
done
