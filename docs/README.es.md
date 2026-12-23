<div align="center">
  <img src="assets/social-preview.png" alt="Ordivo — Organizador nativo de archivos para macOS con ML local, Core ML y MCP" width="100%" />

  <br/>
  <br/>

  <p>
    <a href="../README.md">🇺🇸 English</a>
    ·
    <strong>🇪🇸 Español</strong>
  </p>

  <p>
    <a href="https://github.com/csmunozgonzalez/ordivo/actions/workflows/build.yml">
      <img src="https://github.com/csmunozgonzalez/ordivo/actions/workflows/build.yml/badge.svg" alt="macOS Build & Tests" />
    </a>
    <a href="https://github.com/csmunozgonzalez/ordivo/releases/latest">
      <img src="https://img.shields.io/github/v/release/csmunozgonzalez/ordivo?color=22D3EE&label=Release" alt="Última Release" />
    </a>
    <a href="https://github.com/csmunozgonzalez/ordivo/stargazers">
      <img src="https://img.shields.io/github/stars/csmunozgonzalez/ordivo?style=flat&color=FFB340" alt="GitHub Stars" />
    </a>
    <a href="../LICENSE">
      <img src="https://img.shields.io/badge/License-GPLv3-blue.svg" alt="Licencia: GPL v3" />
    </a>
    <img src="https://img.shields.io/badge/macOS-14.0%2B-black?logo=apple" alt="macOS 14+" />
    <img src="https://img.shields.io/badge/Swift-5%2B%20%7C%20Core%20ML-FA7343?logo=swift&logoColor=white" alt="Swift y Core ML" />
  </p>

  <p>
    <a href="https://github.com/csmunozgonzalez/ordivo/releases/latest"><strong>⬇ Descargar v1.0.0</strong></a>
    ·
    <a href="#demo">Demo</a>
    ·
    <a href="#características">Características</a>
    ·
    <a href="#las-seis-secciones">Interfaz</a>
    ·
    <a href="#requisitos-e-instalación">Instalación</a>
    ·
    <a href="#compilar-desde-el-código-fuente">Compilar</a>
    ·
    <a href="ARCHITECTURE.md">Arquitectura</a>
  </p>
</div>

---

**Ordivo** es un organizador de archivos **100% nativo para macOS** construido con **SwiftUI, AppKit, Apple Vision y Core ML** que clasifica, renombra, deduplica, busca y respalda tus archivos localmente — **sin Electron, sin suscripciones, sin telemetría y con Machine Learning en tu Mac a 0 tokens** (más refuerzo opcional con Ollama / Gemini y un **servidor MCP nativo**).

## Demo

https://github.com/user-attachments/assets/1a380f4c-c5a3-42bd-860b-803e98109a8c

## ¿Por qué Ordivo?

La mayoría de organizadores dependen de reglas rígidas por extensión o suben tus documentos privados y fotos familiares a servidores externos. Ordivo invierte ese enfoque: un motor híbrido local lee PDFs, documentos de Office, hojas de Excel, metadatos EXIF, páginas escaneadas (Apple Vision OCR) y rostros (**SFace en Core ML**) directamente en tu Mac. Cada movimiento verifica integridad **SHA-256** y es 100% reversible desde el Historial.

## Las seis secciones

Cada sección (`⌘1` … `⌘6`, `⌘,` para Ajustes) tiene su propia luz y una sola acción principal:

- **Inicio (`⌘1`)** — Una carpeta de vidrio en 3D (`FolderScene`) con tus archivos reales flotando alrededor. Al pulsar **Ordenar**, muestra a dónde va cada grupo y, si confirmas, los archivos vuelan a la carpeta al ritmo del traslado real. **Deshacer** los devuelve a su sitio. Respeta *Reducir movimiento* de macOS.
- **Organizar (`⌘2`)** — Lista completa con vista previa Quick Look, escaneo multi-carpeta (Descargas, Documentos, Escritorio, iCloud, Google Drive o cualquier carpeta), **Escaneo profundo inteligente** (mantiene intactos los repositorios `.git` como una sola unidad), bandeja **Uno por uno** para archivos dudosos y vista **Para borrar** para temporales y archivos redundantes.
- **Buscar (`⌘3` / `⌘F`)** — Buscador instantáneo sobre lo ya organizado por nombre, carpeta, persona, tipo o año — más búsqueda opcional dentro del contenido vía Spotlight sin descargar archivos de la nube.
- **Personas (`⌘4`)** — Reconocimiento facial 100% offline con **SFace (Core ML)** y alineación de 5 puntos. Etiqueta fotos de referencia, asigna una carpeta por persona, corrige errores con aprendizaje negativo y clasifica fotos automáticamente según quién aparece.
- **Espacio (`⌘5`)** — Limpiador seguro de cachés regenerables (`DerivedData`, `pnpm-store`, `npm`, `pip`, `uv`, Homebrew) y **unificador de copias idénticas por SHA-256** que nunca toca repositorios `.git` ni secretos.
- **Historial (`⌘6`)** — Agrupado por días con verificación SHA-256 y **Deshacer** en un clic restaurando ruta y nombre original exacto.

## Características

| Área | Lo más destacado |
|---|---|
| **ML Local Híbrido + IA Opcional** | Motor incremental Naive Bayes + similitud TF-IDF (0 tokens) que aprende de cada corrección. Refuerzo opcional con **Ollama Local**, **Ollama Cloud** o **Google Gemini** solo cuando hay duda, destilando el aprendizaje de vuelta al ML local. |
| **Lectura Profunda y OCR** | Extrae texto de PDFs (`PDFKit`), activa **Apple Vision OCR** automático en PDFs escaneados e imágenes, lee `.docx`/`.pptx`/`.xlsx`/`.odt`/`.rtf` (incluyendo pestañas de Excel) y detecta 13 tipos de documento (identidad, comprobantes, cuentas de cobro, facturas, DIAN/RUT, extractos bancarios, contratos, diplomas, salud, plantillas). |
| **Reconocimiento Facial (SFace Core ML)** | Alineación facial de 5 puntos (`112×112`) + **SFace** en Core ML (vectores unitarios de 128 floats, Apache-2.0). Reconoce personas, fotos grupales y contexto visual (viajes con GPS EXIF, comida, retratos, mascotas) sin internet. |
| **Renombrado Inteligente y Voz (`🎙`)** | Convierte nombres crípticos (`IMG_4821.jpg`, `2026-08-03_014.pdf`, hashes) en `YYYY-MM-DD_Descripcion_Limpia.ext` protegiendo siempre código y configuraciones. Dictado nativo con `SFSpeechRecognizer` para describir archivos en un clic. |
| **Temporales y "Para borrar"** | Marca descargas como temporales (`1`, `7` o `30` días) con verificación de firma antes de mover a Papelera. Detecta instaladores `.dmg`/`.pkg` ya instalados, ZIPs ya descomprimidos, copias SHA-256 y restos `~$`. Nunca vacía la Papelera de macOS. |
| **Disco Externo + Respaldo 3-2-1 por Tandas** | Mueve archivos a tu disco externo (con cola segura si está desconectado) y respalda en **iCloud Drive**, **Google Drive** o **Google Cloud Storage** (`rclone`/`gcloud`) dejando siempre 5 GB libres en el Mac y liberando copias locales ya subidas. |
| **Espejo Ligero de Repositorios Git** | Excluye repositorios Git pesados con remoto de la nube y deja en su lugar una ficha ligera `REPO_EN_GIT.md` con remoto, rama, commit y comando `git clone`. |
| **Servidor MCP Nativo (`Ordivo --mcp`)** | Servidor JSON-RPC 2.0 por `stdio` con 12 herramientas `ordivo_*` (modo solo lectura opcional y recarga en vivo de la interfaz) para Claude Desktop, Cursor, Antigravity y otros clientes MCP. |
| **Privacidad y Seguridad** | Cero telemetría. Las API keys se guardan solo en el **Llavero de macOS** (`SecretStore.swift`), nunca en `brain.json`. Tu perfil personal vive fuera de git en `Profiles/Personal.swift` con verificación automática anti-fugas. |
| **Interfaz Bilingüe (EN / ES)** | Detecta automáticamente el idioma de macOS (`Automático (macOS)`) e incluye selector instantáneo `🌐 EN / ES` en la barra lateral, el primer arranque y Ajustes — actualiza vistas, menús, fechas y dictado por voz sin reiniciar. |

## Requisitos e Instalación

- **macOS 14.0 (Sonoma) o superior**
- **Apple Silicon (`arm64`) e Intel (`x86_64`)** — binario Universal de macOS

### Instalar desde GitHub Releases

1. Descarga **`Ordivo-v1.0.0-macos-universal.zip`** desde la [última Release](https://github.com/csmunozgonzalez/ordivo/releases/latest).
2. Verifica la huella SHA-256 publicada en las notas de lanzamiento:
   ```bash
   shasum -a 256 Ordivo-v1.0.0-macos-universal.zip
   ```
3. Descomprime y arrastra **`Ordivo.app`** a `/Applications`.
4. **Primer arranque (compilación open-source con firma ad-hoc):** clic derecho sobre `Ordivo.app` → **Abrir** (o autorízala una vez en *Ajustes del Sistema → Privacidad y Seguridad*). En macOS 15 (Sequoia) o superior, si macOS sigue bloqueando la app ad-hoc, limpia el atributo de cuarentena una sola vez:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Ordivo.app
   ```

## Compilar desde el código fuente

Solo requiere macOS 14+ y **Xcode 15+** (necesario para las macros `@Observable` de SwiftUI; sin Electron, sin CocoaPods ni dependencias externas).

```bash
git clone https://github.com/csmunozgonzalez/ordivo.git
cd ordivo
./build.sh
open Ordivo.app
```

### Perfil personal y versión para compartir

```bash
# Compila con Profiles/Personal.swift si existe (si no, usa Generic.swift)
./build.sh

# Crea dist/Ordivo.app Universal (arm64 + x86_64) neutra y verifica 0 fugas de datos personales
./build.sh --compartir --universal

# Corre todos los tests aislados (sin tocar brain.json, caras ni Llavero)
Tests/run.sh --generico
```

## Contribuciones y Licencia

Las contribuciones, reportes de errores y propuestas son bienvenidas. Revisa [CONTRIBUTING.md](../CONTRIBUTING.md), [SECURITY.md](../SECURITY.md) y [ARCHITECTURE.md](ARCHITECTURE.md).

Si Ordivo te ayuda a mantener tu Mac ordenado y privado, ¡considérale una ⭐ en GitHub!

- **Código fuente de Ordivo:** [GNU General Public License v3.0](../LICENSE) — Copyright © 2026 Cristian Muñoz (`csmunozgonzalez`).
- **Modelo facial SFace incluido:** [Apache License 2.0](../Assets/FaceModel/LICENSE-SFace.txt) (OpenCV Zoo).
