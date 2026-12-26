#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"

# ./build.sh             tu Ordivo, con tu perfil personal (Profiles/Personal.swift) si existe
# ./build.sh --compartir versión para otras personas: perfil genérico, en dist/Ordivo.app,
#                        y comprueba que no lleva ningún texto de tu perfil personal
# ./build.sh --universal compila binario Universal (Apple Silicon arm64 + Intel x86_64)
SHARE=0
UNIVERSAL=0
for arg in "$@"; do
    case "$arg" in
        --compartir) SHARE=1 ;;
        --universal) UNIVERSAL=1 ;;
        *) echo "Uso: ./build.sh [--compartir] [--universal]" >&2; exit 2 ;;
    esac
done
if [ "$SHARE" = 1 ]; then
    PROFILE="$ROOT/Profiles/Generic.swift"
    APP_BUNDLE="${ORDIVO_OUTPUT:-$ROOT/dist/Ordivo.app}"
    rm -rf "$APP_BUNDLE"
elif [ -f "$ROOT/Profiles/Personal.swift" ]; then
    PROFILE="$ROOT/Profiles/Personal.swift"
    APP_BUNDLE="${ORDIVO_OUTPUT:-$ROOT/Ordivo.app}"
else
    PROFILE="$ROOT/Profiles/Generic.swift"
    APP_BUNDLE="${ORDIVO_OUTPUT:-$ROOT/Ordivo.app}"
fi
echo "Perfil: $(basename "$PROFILE" .swift)"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"
RAW_IMG="$ROOT/Assets/AppIconRaw.png"
ICONSET="$ROOT/Assets/AppIcon.iconset"

mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$ICONSET"

# 1 & 2. Build macOS squircle AppIcon.icns only if missing
if [ ! -f "$RESOURCES_DIR/AppIcon.icns" ]; then
swift - "$RAW_IMG" "$ROOT/Assets/AppIconSquircle.png" <<'SWIFT_EOF'
import AppKit
import CoreGraphics

let args = CommandLine.arguments
guard args.count >= 3,
      let srcImg = NSImage(contentsOfFile: args[1]),
      let cgSrc = srcImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    exit(1)
}

let size: CGFloat = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: Int(size),
    height: Int(size),
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { exit(1) }

ctx.interpolationQuality = .high

// Standard macOS Big Sur/Sequoia icon inset (~100px margin on 1024 canvas, 824x824 icon)
let inset: CGFloat = 100
let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let radius: CGFloat = rect.width * 0.225
let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

// Subtle shadow behind squircle
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 34, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
ctx.addPath(path)
ctx.setFillColor(CGColor(red: 0.05, green: 0.05, blue: 0.12, alpha: 1))
ctx.fillPath()
ctx.restoreGState()

// Clip and draw icon artwork
ctx.saveGState()
ctx.addPath(path)
ctx.clip()
ctx.draw(cgSrc, in: rect)

// Crisp subtle glass rim
ctx.addPath(path)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
ctx.setLineWidth(4)
ctx.strokePath()
ctx.restoreGState()

guard let outCG = ctx.makeImage() else { exit(1) }
let rep = NSBitmapImageRep(cgImage: outCG)
guard let pngData = rep.representation(using: .png, properties: [:]) else { exit(1) }
try pngData.write(to: URL(fileURLWithPath: args[2]))
SWIFT_EOF

# 2. Generate all macOS iconset resolutions and compile AppIcon.icns
SQUIRCLE="$ROOT/Assets/AppIconSquircle.png"
for sz in 16 32 128 256 512; do
    sips -z $sz $sz "$SQUIRCLE" --out "$ICONSET/icon_${sz}x${sz}.png" >/dev/null
    sz2=$((sz * 2))
    sips -z $sz2 $sz2 "$SQUIRCLE" --out "$ICONSET/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$RESOURCES_DIR/AppIcon.icns"
fi

# 3. Write Info.plist
cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>es</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>Ordivo</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.cristianmunoz.ordivo</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Ordivo</string>
    <key>CFBundleDisplayName</key>
    <string>Ordivo</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.1</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Ordivo uses the microphone when you click voice dictation to describe a file and automatically assign its folder and clean name.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Ordivo transcribes your voice locally on macOS to classify and rename files without sending audio to external servers.</string>
</dict>
</plist>
PLIST

# 4. Compile Swift sources natively (current arch or Universal arm64 + x86_64)
BUILD_TMP=$(mktemp -d "${TMPDIR:-/tmp}/ordivo-build.XXXXXX")
export TMPDIR="$BUILD_TMP"
trap 'rm -rf "$BUILD_TMP"' EXIT

COMMON_SWIFTC_FLAGS=(
    -O
    -parse-as-library
    -swift-version 5
    -framework AppKit
    -framework SwiftUI
    -framework PDFKit
    -framework UniformTypeIdentifiers
    -framework Quartz
    -framework QuickLookThumbnailing
    -framework Vision
    -framework ImageIO
    -framework Speech
    -framework AVFoundation
    -framework Security
    -framework CoreML
)

SWIFT_SOURCES=(
    "$ROOT/Sources/Localization.swift"
    "$ROOT/Sources/DocumentAnalysis.swift"
    "$ROOT/Sources/Models.swift"
    "$ROOT/Sources/SecretStore.swift"
    "$ROOT/Sources/AppPaths.swift"
    "$PROFILE"
    "$ROOT/Sources/SmartRenamer.swift"
    "$ROOT/Sources/VoiceClassifier.swift"
    "$ROOT/Sources/FaceEmbedder.swift"
    "$ROOT/Sources/FaceRecognitionService.swift"
    "$ROOT/Sources/FeatureExtractor.swift"
    "$ROOT/Sources/HybridClassifier.swift"
    "$ROOT/Sources/VoiceBatch.swift"
    "$ROOT/Sources/VoiceBatchView.swift"
    "$ROOT/Sources/Cleanup.swift"
    "$ROOT/Sources/CleanupView.swift"
    "$ROOT/Sources/FileOrganizerService.swift"
    "$ROOT/Sources/CloudBackup.swift"
    "$ROOT/Sources/CacheCleanerService.swift"
    "$ROOT/Sources/FolderAuditorService.swift"
    "$ROOT/Sources/UpdateChecker.swift"
    "$ROOT/Sources/MCPServer.swift"
    "$ROOT/Sources/DownloadsWatcher.swift"
    "$ROOT/Sources/Discard.swift"
    "$ROOT/Sources/QuickLookPreview.swift"
    "$ROOT/Sources/AppState.swift"
    "$ROOT/Sources/FileSearch.swift"
    "$ROOT/Sources/FileSearchView.swift"
    "$ROOT/Sources/FloatingPanels.swift"
    "$ROOT/Sources/DownloadCard.swift"
    "$ROOT/Sources/Theme.swift"
    "$ROOT/Sources/FolderScene.swift"
    "$ROOT/Sources/HomeView.swift"
    "$ROOT/Sources/OrganizeView.swift"
    "$ROOT/Sources/DiscardView.swift"
    "$ROOT/Sources/PeopleView.swift"
    "$ROOT/Sources/SpaceView.swift"
    "$ROOT/Sources/HistoryView.swift"
    "$ROOT/Sources/SettingsView.swift"
    "$ROOT/Sources/MainWindowView.swift"
    "$ROOT/Sources/FirstLaunchView.swift"
    "$ROOT/Sources/MainMenu.swift"
    "$ROOT/Sources/AppDelegate.swift"
    "$ROOT/Sources/main.swift"
)

if [ "$UNIVERSAL" = 1 ]; then
    SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
    echo "Compilando binario Universal (arm64 + x86_64)…"
    swiftc -sdk "$SDK_PATH" -target arm64-apple-macos14.0 "${COMMON_SWIFTC_FLAGS[@]}" -o "$BUILD_TMP/Ordivo-arm64" "${SWIFT_SOURCES[@]}"
    swiftc -sdk "$SDK_PATH" -target x86_64-apple-macos14.0 "${COMMON_SWIFTC_FLAGS[@]}" -o "$BUILD_TMP/Ordivo-x86_64" "${SWIFT_SOURCES[@]}"
    lipo -create -output "$MACOS_DIR/Ordivo" "$BUILD_TMP/Ordivo-arm64" "$BUILD_TMP/Ordivo-x86_64"
else
    swiftc "${COMMON_SWIFTC_FLAGS[@]}" -o "$MACOS_DIR/Ordivo" "${SWIFT_SOURCES[@]}"
fi

# Modelo de reconocimiento facial (SFace, Apache 2.0) compilado para Core ML.
rm -rf "$RESOURCES_DIR/SFace.mlmodelc"
xcrun coremlcompiler compile "$ROOT/Assets/FaceModel/SFace.mlpackage" "$RESOURCES_DIR" >/dev/null
cp "$ROOT/Assets/FaceModel/LICENSE-SFace.txt" "$RESOURCES_DIR/"
cp "$ROOT/LICENSE" "$RESOURCES_DIR/LICENSE.txt"

# Offline voice analysis helpers live inside the signed app.
mkdir -p "$RESOURCES_DIR/Audio" "$CONTENTS/Helpers"
cp "$ROOT/Tools/Audio/"{index,batch}.py "$RESOURCES_DIR/Audio/"
if [ "$UNIVERSAL" = 1 ]; then
    SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
    swiftc -O -sdk "$SDK_PATH" -target arm64-apple-macos14.0 "$ROOT/Tools/Audio/engine.swift" -o "$BUILD_TMP/VoiceEngine-arm64"
    swiftc -O -sdk "$SDK_PATH" -target x86_64-apple-macos14.0 "$ROOT/Tools/Audio/engine.swift" -o "$BUILD_TMP/VoiceEngine-x86_64"
    lipo -create -output "$CONTENTS/Helpers/VoiceEngine" "$BUILD_TMP/VoiceEngine-arm64" "$BUILD_TMP/VoiceEngine-x86_64"
else
    swiftc -O "$ROOT/Tools/Audio/engine.swift" -o "$CONTENTS/Helpers/VoiceEngine"
fi
codesign --force --sign - "$CONTENTS/Helpers/VoiceEngine"

# 5. Ad-hoc sign so macOS Gatekeeper/LaunchServices runs cleanly
codesign --force --deep --sign - "$APP_BUNDLE"

# 6. Versión para compartir: ningún texto propio del perfil personal puede quedar dentro.
if [ "$SHARE" = 1 ] && [ -f "$ROOT/Profiles/Personal.swift" ]; then
    if ! python3 -I "$ROOT/Tools/check_profile_leaks.py" "$ROOT" "$MACOS_DIR/Ordivo"; then
        rm -rf "$APP_BUNDLE"
        echo "❌ La versión para compartir contenía datos personales. Se borró." >&2
        exit 1
    fi
fi

echo "✅ Ordivo.app compiled successfully at $APP_BUNDLE"
