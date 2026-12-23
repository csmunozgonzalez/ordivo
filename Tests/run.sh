#!/bin/bash
# Compila y corre los tests de Ordivo sin tocar tus datos reales.
#
#   Tests/run.sh               todos los tests
#   Tests/run.sh Brain Dup     solo los que contienen esos nombres
#   Tests/run.sh --generico    con el perfil genérico (el de la versión para compartir)
#   Tests/run.sh --list        lista los tests
#   Tests/run.sh --clean       borra lo compilado (.build/tests)
#
# Con tu perfil personal también corren los tests privados de Profiles/PersonalTests/.
#
# Los tests se compilan con -D ORDIVO_TESTS. En esa compilación Ordivo guarda
# todo (brain.json, caras, cachés, índices, LaunchAgent) en una carpeta temporal
# distinta para cada test, y las API keys solo en memoria: nunca abre tu
# Application Support real ni el Llavero. La carpeta se borra al terminar.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/.build/tests"
FRAMEWORKS=(AppKit SwiftUI PDFKit UniformTypeIdentifiers Quartz QuickLookThumbnailing Vision ImageIO Speech AVFoundation Security CoreML)
# Pilotos que se lanzan a mano sobre una carpeta concreta: no son tests automáticos.
MANUAL=(DocumentPilot)

PERSONAL_TESTS="$ROOT/Profiles/PersonalTests"

case "${1:-}" in
    --clean) rm -rf "$ROOT/.build/tests" "$ROOT/.build/tests-generico"; echo "Borrado .build/tests*"; exit 0 ;;
    -h|--help) sed -n 2,14p "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
esac

# El mismo perfil que ./build.sh: el personal si existe; con --generico, el de compartir.
PROFILE="$ROOT/Profiles/Generic.swift"
if [ "${1:-}" = --generico ]; then
    shift
    BUILD="$ROOT/.build/tests-generico"
elif [ -f "$ROOT/Profiles/Personal.swift" ]; then
    PROFILE="$ROOT/Profiles/Personal.swift"
fi

all_tests() {
    local f name
    for f in "$ROOT"/Tests/*.swift; do
        name="$(basename "$f" .swift)"
        [[ " ${MANUAL[*]} " == *" $name "* ]] || echo "$name"
    done
    if [ "$PROFILE" = "$ROOT/Profiles/Personal.swift" ]; then
        for f in "$PERSONAL_TESTS"/*.swift; do [ -f "$f" ] && basename "$f" .swift; done
    fi
}
test_source() {
    if [ -f "$ROOT/Tests/$1.swift" ]; then echo "$ROOT/Tests/$1.swift"; else echo "$PERSONAL_TESTS/$1.swift"; fi
}

[ "${1:-}" = --list ] && { all_tests; exit 0; }
echo "Perfil: $(basename "$PROFILE" .swift)"

SELECTED=()
while read -r name; do
    if [ $# -eq 0 ]; then SELECTED+=("$name"); continue; fi
    for want in "$@"; do
        if [[ "$(tr '[:upper:]' '[:lower:]' <<<"$name")" == *"$(tr '[:upper:]' '[:lower:]' <<<"$want")"* ]]; then
            SELECTED+=("$name"); break
        fi
    done
done < <(all_tests)
if [ ${#SELECTED[@]} -eq 0 ]; then
    echo "Ningún test coincide con: $*" >&2
    echo "Disponibles: $(all_tests | tr '\n' ' ')" >&2
    exit 2
fi

mkdir -p "$BUILD/logs" "$BUILD/tmp"
SYSTEM_TMP="${TMPDIR:-/tmp}"
export TMPDIR="$BUILD/tmp/"   # temporales del compilador
FW_FLAGS=()
for fw in "${FRAMEWORKS[@]}"; do FW_FLAGS+=(-framework "$fw"); done
COMMON=(-Onone -parse-as-library -swift-version 5 -D ORDIVO_TESTS)

hash_of() { cat "$@" | shasum -a 256 | cut -c1-16; }
seconds_since() { echo $(( $(date +%s) - $1 )); }

# 1. Toda la app menos main.swift, una sola vez, como biblioteca. Se reutiliza
#    mientras Sources/ no cambie.
CORE_SOURCES=()
for f in "$ROOT"/Sources/*.swift; do [ "$(basename "$f")" = main.swift ] || CORE_SOURCES+=("$f"); done
CORE_SOURCES+=("$PROFILE")
CORE_KEY="$( { swiftc --version 2>&1; echo "${COMMON[*]}"; cat "${CORE_SOURCES[@]}"; } | shasum -a 256 | cut -c1-16 )"
if [ "$(cat "$BUILD/core.key" 2>/dev/null)" != "$CORE_KEY" ] || [ ! -f "$BUILD/libOrdivoCore.a" ]; then
    echo "Compilando Ordivo para tests (la primera vez tarda un par de minutos)…"
    start=$(date +%s)
    rm -f "$BUILD/core.key" "$BUILD"/*.key
    if ! swiftc "${COMMON[@]}" -enable-testing -module-name OrdivoCore \
            -emit-library -static -emit-module -emit-module-path "$BUILD/OrdivoCore.swiftmodule" \
            -o "$BUILD/libOrdivoCore.a" "${CORE_SOURCES[@]}" > "$BUILD/logs/OrdivoCore.build.log" 2>&1; then
        grep -E "error:" "$BUILD/logs/OrdivoCore.build.log" | head -20
        echo "❌ Ordivo no compila. Registro completo: $BUILD/logs/OrdivoCore.build.log"
        exit 1
    fi
    echo "$CORE_KEY" > "$BUILD/core.key"
    echo "   listo en $(seconds_since "$start") s"
fi

# El modelo de caras, compilado una vez para los tests (se pasa con ORDIVO_FACE_MODEL).
FACE_MODEL="$BUILD/SFace.mlmodelc"
if [ ! -d "$FACE_MODEL" ] || [ "$ROOT/Assets/FaceModel/SFace.mlpackage" -nt "$FACE_MODEL" ]; then
    rm -rf "$FACE_MODEL"
    xcrun coremlcompiler compile "$ROOT/Assets/FaceModel/SFace.mlpackage" "$BUILD" > "$BUILD/logs/SFace.build.log" 2>&1 \
        || { echo "❌ No se pudo compilar el modelo de caras. Registro: $BUILD/logs/SFace.build.log"; exit 1; }
fi

# 2. Cada test por separado, en paralelo: solo su archivo, enlazado con la biblioteca.
build_test() {
    local name="$1" src; src="$(test_source "$1")"
    local key; key="$CORE_KEY-$(hash_of "$src")"
    [ "$(cat "$BUILD/$name.key" 2>/dev/null)" = "$key" ] && [ -x "$BUILD/$name" ] && return 0
    rm -f "$BUILD/$name.key"
    swiftc "${COMMON[@]}" -I "$BUILD" -Xfrontend -testable-import-module -Xfrontend OrdivoCore \
        "${FW_FLAGS[@]}" -o "$BUILD/$name" "$src" "$BUILD/libOrdivoCore.a" \
        > "$BUILD/logs/$name.build.log" 2>&1 || return 1
    echo "$key" > "$BUILD/$name.key"
}
PIDS=()
for name in "${SELECTED[@]}"; do build_test "$name" & PIDS+=($!); done
BUILD_FAILED=()
for i in "${!SELECTED[@]}"; do wait "${PIDS[$i]}" || BUILD_FAILED+=("${SELECTED[$i]}"); done

# 3. Requisitos externos de algunos tests. Si faltan, el test se omite (no falla).
missing_for() {
    case "$1" in
        VoiceBatchWorkflow)
            local model="$HOME/Library/Application Support/superwhisper/models/argmaxinc/ctckit-pro/canary-1b-v2_474MB"
            [ -x /opt/homebrew/bin/python3 ] || { echo "falta Python de Homebrew"; return; }
            [ -x /opt/homebrew/bin/ffmpeg ] || { echo "falta FFmpeg de Homebrew"; return; }
            [ -x "$ROOT/Ordivo.app/Contents/Helpers/VoiceEngine" ] || { echo "falta Ordivo.app compilada (./build.sh)"; return; }
            [ -f "$model/vocab.json" ] || { echo "falta el modelo Canary de Superwhisper"; return; }
            ;;
    esac
}
prepare_args() {
    ARGS=()
    case "$1" in
        VoiceBatchWorkflow)
            local sample="$BUILD/tmp/muestra.ogg"   # 2 s de tono, generado aquí
            [ -s "$sample" ] || /opt/homebrew/bin/ffmpeg -v error -y -f lavfi -i "sine=frequency=440:duration=2" \
                -ac 1 -c:a libopus "$sample" || return 1
            ARGS=("$sample" "$ROOT/Ordivo.app")
            ;;
    esac
}

# 4. Correr cada test en su propia carpeta temporal.
HOMES_ROOT="$(mktemp -d "${SYSTEM_TMP%/}/ordivo-tests.XXXXXX")"
trap 'rm -rf "$HOMES_ROOT"' EXIT
PASSED=(); FAILED=(); SKIPPED=()
for name in "${SELECTED[@]}"; do
    if [[ " ${BUILD_FAILED[*]-} " == *" $name "* ]]; then
        echo "❌ $name no compila"
        grep -E "error:" "$BUILD/logs/$name.build.log" | head -10 | sed 's/^/   /'
        FAILED+=("$name"); continue
    fi
    reason="$(missing_for "$name")"
    if [ -n "$reason" ]; then
        echo "⏭  $name omitido: $reason"
        SKIPPED+=("$name"); continue
    fi
    if ! prepare_args "$name"; then
        echo "❌ $name: no se pudieron preparar sus datos de prueba"; FAILED+=("$name"); continue
    fi

    home="$HOMES_ROOT/$name"
    mkdir -p "$home/tmp"
    start=$(date +%s)
    log="$BUILD/logs/$name.log"
    # Entre llaves, el aviso de bash cuando el test se cae va al registro y no a la pantalla.
    if { ORDIVO_TEST_HOME="$home" ORDIVO_FACE_MODEL="$FACE_MODEL" TMPDIR="$home/tmp/" "$BUILD/$name" ${ARGS[@]+"${ARGS[@]}"}; } > "$log" 2>&1; then
        echo "✅ $name ($(seconds_since "$start") s)"
        PASSED+=("$name")
    else
        echo "❌ $name ($(seconds_since "$start") s). Últimas líneas:"
        grep -v "CoreGraphics" "$log" | tail -15 | sed 's/^/   /'
        echo "   Registro completo: $log"
        FAILED+=("$name")
    fi
    rm -rf "$home"
done

# 5. Nada del perfil personal fuera de Profiles/Personal.swift (solo si existe).
if [ $# -eq 0 ] && [ -f "$ROOT/Profiles/Personal.swift" ]; then
    if leaks="$(python3 -I "$ROOT/Tools/check_profile_leaks.py" "$ROOT" 2>&1)"; then
        echo "✅ Sin datos personales fuera de Profiles/Personal.swift"
        PASSED+=("perfil")
    else
        echo "❌ Hay datos personales fuera de Profiles/Personal.swift:"
        echo "$leaks" | tail -n +2 | head -15
        FAILED+=("perfil")
    fi
fi

echo
echo "Resultado: ${#PASSED[@]} bien, ${#FAILED[@]} fallaron, ${#SKIPPED[@]} omitidos."
[ ${#FAILED[@]} -eq 0 ]
