#!/usr/bin/env python3
"""Comprueba que ningún dato del perfil personal aparece fuera de Profiles/Personal.swift.

Uso: check_profile_leaks.py <raíz del proyecto> [binario de la versión para compartir]

Lee la lista Profile.privateMarkers de Profiles/Personal.swift (nombres, empresas,
clientes, correos...) y la busca en todo lo que se guarda en git o entra en la app:
Sources, Profiles/Generic.swift, Tests, Tools, build.sh y README. Si se indica un
binario, busca también en sus textos. Sin perfil personal no hay nada que comprobar.

El identificador de la app (CFBundleIdentifier en build.sh) identifica al
desarrollador y va en todas las versiones, así que no cuenta. Tampoco cuenta la
dirección pública del repositorio que consulta el aviso de actualizaciones, y solo
completa (usuario/ordivo): el usuario suelto sí se marca.
"""
import pathlib
import re
import subprocess
import sys
import unicodedata


def fold(text):
    return unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode().lower()


def main():
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
    personal = root / "Profiles" / "Personal.swift"
    if not personal.exists():
        print("Sin perfil personal: nada que comprobar.")
        return 0
    match = re.search(r"static let privateMarkers[^=]*=\s*\[(.*?)\]", personal.read_text(), re.S)
    if not match:
        print("Profiles/Personal.swift no define Profile.privateMarkers.", file=sys.stderr)
        return 1
    markers = sorted({fold(m) for m in re.findall(r'"((?:[^"\\]|\\.)*)"', match.group(1)) if len(m) >= 4})
    bundle = re.search(r"<key>CFBundleIdentifier</key>\s*<string>([^<]+)</string>", (root / "build.sh").read_text())
    allowed_code = [fold(bundle.group(1))] if bundle else []
    updates = root / "Sources" / "UpdateChecker.swift"
    repo = re.search(r"https://api\.github\.com/repos/([\w-]+/ordivo)/releases/latest", updates.read_text()) if updates.exists() else None
    if repo:
        allowed_code.append(fold(repo.group(1)))

    def clean(text, is_doc=False):
        text = fold(text)
        for name in allowed_code:
            text = text.replace(name, "")
        if is_doc:
            # Allow public GitHub repository URLs/handles and standard GPLv3 copyright attribution in docs
            text = re.sub(r"https?://github\.com/[a-z0-9-]+/ordivo", "", text)
            text = re.sub(r"https?://img\.shields\.io/github/[^\"'\s?]+/ordivo", "", text)
            text = re.sub(r"@[a-z0-9-]+", "", text)
            text = re.sub(r"copyright[^\n]+", "", text)
        return text

    code_files = [root / "build.sh", root / "Profiles" / "Generic.swift"]
    code_files += sorted((root / "Sources").glob("*.swift")) + sorted((root / "Tests").glob("*"))
    for pattern in ("*.py", "*.sh", "*.swift"):
        code_files += sorted((root / "Tools").rglob(pattern))

    doc_files = [
        root / "README.md", root / "CHANGELOG.md",
        root / "CONTRIBUTING.md", root / "SECURITY.md", root / "CODE_OF_CONDUCT.md",
    ]
    if (root / "docs").exists():
        doc_files += sorted((root / "docs").rglob("*.md"))
    if (root / ".github").exists():
        for pattern in ("*.yml", "*.yaml", "*.md"):
            doc_files += sorted((root / ".github").rglob(pattern))
    doc_files += sorted((root / "Tools").rglob("*.md"))

    found = []
    for path, is_doc in [(p, False) for p in code_files] + [(p, True) for p in doc_files]:
        if not path.is_file():
            continue
        for number, line in enumerate(path.read_text(errors="ignore").splitlines(), 1):
            folded = clean(line, is_doc=is_doc)
            found += [f"{path.relative_to(root)}:{number}: «{m}»" for m in markers if m in folded]

    if len(sys.argv) > 2:
        output = subprocess.run(["strings", "-a", "-n", "4", sys.argv[2]], capture_output=True, text=True, errors="ignore").stdout
        folded = clean(output, is_doc=False)
        found += [f"{pathlib.Path(sys.argv[2]).name}: «{m}»" for m in markers if m in folded]

    if found:
        print("Datos del perfil personal fuera de Profiles/Personal.swift:", file=sys.stderr)
        for line in found[:40]:
            print("  " + line, file=sys.stderr)
        if len(found) > 40:
            print(f"  … y {len(found) - 40} más", file=sys.stderr)
        return 1
    print(f"Sin datos personales fuera del perfil ({len(markers)} marcas revisadas).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
