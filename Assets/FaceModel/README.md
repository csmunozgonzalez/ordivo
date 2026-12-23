# Modelo de reconocimiento facial

`SFace.mlpackage` es SFace (MobileFaceNet entrenado con la pérdida SFace), convertido a Core ML para Ordivo.
Da una huella de 128 números por cara alineada a 112×112 (RGB de 0 a 255; la normalización va dentro del modelo).

- Origen: [opencv_zoo/models/face_recognition_sface](https://github.com/opencv/opencv_zoo/tree/main/models/face_recognition_sface),
  archivo `face_recognition_sface_2021dec.onnx` (sha256 `0ba9fbfa01b5270c96627c4ef784da859931e02f04419c829e83484087c34e79`).
- Licencia: Apache 2.0 (`LICENSE-SFace.txt`, que también va dentro de Ordivo.app).
- Precisión publicada en LFW: 99,40 %.

## Cómo se usa

`Sources/FaceEmbedder.swift`: Vision detecta cada cara y sus ojos, nariz y boca; la cara se endereza a la plantilla
de 112×112 y SFace saca la huella. `FaceRecognitionService` compara huellas con 1 − coseno (umbral por defecto 0,50).
`./build.sh` compila el modelo a `Ordivo.app/Contents/Resources/SFace.mlmodelc`; `Tests/run.sh` lo compila en
`.build/tests` y lo pasa a los tests con `ORDIVO_FACE_MODEL`.

## Volver a convertirlo

```bash
uv venv --python 3.12 /tmp/sface-venv
VIRTUAL_ENV=/tmp/sface-venv uv pip install "torch==2.7.0" "torchvision==0.22.0" onnx onnx2torch coremltools numpy
/tmp/sface-venv/bin/python Tools/FaceModel/convertir_sface.py face_recognition_sface_2021dec.onnx Assets/FaceModel/SFace.mlpackage
```

`torch` más nuevo que 2.7 no funciona con `coremltools` 9. El script comprueba que Core ML da lo mismo que PyTorch
(coseno > 0,999). Ojo: `onnx.reference` calcula mal las BatchNormalization de este modelo; no sirve de referencia.

## Migrar huellas viejas

Las huellas del motor anterior (Vision FeaturePrint) no se pueden comparar con las de SFace. Para pasar las personas
ya enseñadas sin volver a etiquetarlas:

```bash
Tools/FaceModel/migrar_caras.sh ~/Library/Application\ Support/Ordivo/faces.json faces.nuevo.json <carpeta de fotos>...
```

Busca cada foto por nombre, identifica la cara exacta repitiendo la detección vieja y saca la huella nueva. También mide
los dos motores con esas caras. Con `FACE_DEBUG_DIR=<carpeta>` guarda una hoja con las caras alineadas.
