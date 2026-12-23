#!/bin/bash
# Compila y corre migrar_caras.swift con el mismo motor de caras que Ordivo.
#   Tools/FaceModel/migrar_caras.sh <faces.json> <salida.json> <carpeta de fotos>...
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$ROOT/.build/face-tools"
mkdir -p "$WORK"
[ -d "$WORK/SFace.mlmodelc" ] && [ "$WORK/SFace.mlmodelc" -nt "$ROOT/Assets/FaceModel/SFace.mlpackage" ] || {
    rm -rf "$WORK/SFace.mlmodelc"
    xcrun coremlcompiler compile "$ROOT/Assets/FaceModel/SFace.mlpackage" "$WORK" >/dev/null
}
# Con varios archivos, el código suelto solo se permite en uno llamado main.swift.
cp "$ROOT/Tools/FaceModel/migrar_caras.swift" "$WORK/main.swift"
swiftc -O -o "$WORK/migrar_caras" "$ROOT/Sources/FaceEmbedder.swift" "$WORK/main.swift"
ORDIVO_FACE_MODEL="$WORK/SFace.mlmodelc" "$WORK/migrar_caras" "$@"
