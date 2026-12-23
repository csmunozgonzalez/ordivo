#!/bin/bash
# Compila y corre etiquetar_personas.swift con el mismo código de caras que Ordivo.
#   Tools/FaceModel/etiquetar_personas.sh <carpeta> <informe.tsv> [--muestras <carpeta>] [--aplicar]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$ROOT/.build/face-tools"
mkdir -p "$WORK"
if [ ! -d "$WORK/SFace.mlmodelc" ] || [ "$ROOT/Assets/FaceModel/SFace.mlpackage" -nt "$WORK/SFace.mlmodelc" ]; then
    rm -rf "$WORK/SFace.mlmodelc"
    xcrun coremlcompiler compile "$ROOT/Assets/FaceModel/SFace.mlpackage" "$WORK" >/dev/null
fi
# Con varios archivos, el código suelto solo se permite en uno llamado main.swift.
mkdir -p "$WORK/etiquetar"
cp "$ROOT/Tools/FaceModel/etiquetar_personas.swift" "$WORK/etiquetar/main.swift"
swiftc -O -o "$WORK/etiquetar_personas" \
    "$ROOT/Sources/FaceEmbedder.swift" "$ROOT/Sources/FaceRecognitionService.swift" \
    "$ROOT/Sources/AppPaths.swift" "$ROOT/Tools/FaceModel/secretos_vacios.swift" "$WORK/etiquetar/main.swift"
ORDIVO_FACE_MODEL="$WORK/SFace.mlmodelc" "$WORK/etiquetar_personas" "$@"
