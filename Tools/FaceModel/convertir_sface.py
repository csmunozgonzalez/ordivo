"""Convierte SFace (ONNX) a Core ML y comprueba que da los mismos números.

Uso: python convertir.py <sface.onnx> <salida.mlpackage>
Entrada del modelo: "data" [1,3,112,112] RGB 0-255 (la normalización va dentro).
Salida: "embedding" [1,128].
"""
import sys

import coremltools as ct
import numpy as np
import onnx
import torch
from onnx2torch import convert

src, dst = sys.argv[1], sys.argv[2]
onnx_model = onnx.load(src)
net = convert(onnx_model).eval()

example = torch.rand(1, 3, 112, 112) * 255
with torch.no_grad():
    traced = torch.jit.trace(net, example)

mlmodel = ct.convert(
    traced,
    inputs=[ct.TensorType(name="data", shape=(1, 3, 112, 112), dtype=np.float32)],
    outputs=[ct.TensorType(name="embedding", dtype=np.float32)],
    convert_to="mlprogram",
    compute_precision=ct.precision.FLOAT16,
    minimum_deployment_target=ct.target.macOS14,
)
mlmodel.short_description = "SFace (MobileFaceNet): huella de 128 números por cara alineada 112x112, RGB 0-255."
mlmodel.license = "Apache-2.0 · github.com/opencv/opencv_zoo/tree/main/models/face_recognition_sface"
mlmodel.author = "Yaoyao Zhong (SFace); conversión ONNX de Chengrui Wang; Core ML para Ordivo"
mlmodel.save(dst)

# Comprobación 1: la primera BatchNormalization calculada a mano coincide con PyTorch.
# (onnx.reference.ReferenceEvaluator calcula mal esta BatchNormalization, así que no sirve de referencia.)
init = {i.name: onnx.numpy_helper.to_array(i) for i in onnx_model.graph.initializer}
first_bn = next(m for m in net.modules() if isinstance(m, torch.nn.BatchNorm2d))
g, b, mu, var = (init[f"conv_1_batchnorm_{k}"] for k in ("gamma", "beta", "moving_mean", "moving_var"))
assert np.allclose(first_bn.weight.detach().numpy(), g) and np.allclose(first_bn.running_var.numpy(), var)
assert abs(first_bn.eps - 1e-3) < 1e-9

# Comprobación 2: PyTorch vs Core ML con varias entradas.
reloaded = ct.models.MLModel(dst)
rng = np.random.default_rng(7)
worst = 1.0
for _ in range(4):
    x = (rng.random((1, 3, 112, 112)) * 255).astype(np.float32)
    with torch.no_grad():
        a = net(torch.from_numpy(x)).numpy().ravel()
    b = reloaded.predict({"data": x})["embedding"].ravel()
    cos = float(np.dot(a, b) / (np.linalg.norm(a) * np.linalg.norm(b)))
    worst = min(worst, cos)
print(f"parecido PyTorch vs Core ML (coseno, peor de 4): {worst:.5f}")
assert worst > 0.999, "Core ML no reproduce el modelo"
