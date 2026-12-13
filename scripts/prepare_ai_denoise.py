#!/usr/bin/env python3
"""把 AlcedoStudio 的 AI 降噪 ONNX 转成 Core ML 并内置到本机模型目录。

本机验证工具，不进 App 构建，也不进 git 的包产物。上游 feed 的 macOS
包里只有 FP16 ONNX，没有编译好的 Core ML；coremltools 9 又移除了 ONNX
转换器，所以路径是 ONNX -> onnx2torch -> TorchScript -> Core ML MLProgram。

依赖（本机已装）：
  pip install onnx2torch coremltools onnx

用法：
  python3 scripts/prepare_ai_denoise.py --tiles 512 768 1024

模型输出是 FP32 张量 [1,3,2H,2W]（内部 FP16 计算），数值与 PyTorch FP16
在 1/255 量级内一致。运行时 tile 尺寸必须 >=256 且为 16 的倍数。
"""

import argparse
import hashlib
import json
import os
import shutil
import sys
import urllib.request
from pathlib import Path

FEED = "https://static.aoraw.org/ai-models/v1"
PACKAGE_ID = "alcedo-ai-denoise"
MANIFEST_URL = f"{FEED}/manifest.json"
WORK = Path(os.environ.get("CAMIMG_AI_CACHE", "/tmp/camimg-ai/denoise"))
MODEL_DIR_NAME = "CamImg/models"


def die(msg):
    print(f"错误：{msg}", file=sys.stderr)
    sys.exit(1)


def find_package():
    with urllib.request.urlopen(MANIFEST_URL, timeout=30) as r:
        manifest = json.load(r)
    for pkg in manifest.get("packages", []):
        if pkg.get("id") == PACKAGE_ID:
            return pkg["artifacts"]["macos-arm64"]
    die("feed 里没有 macOS 降噪包")


def download_and_verify(artifact):
    url = artifact["url"]
    expected = artifact["sha256"]
    dst = WORK / Path(url).name
    if not dst.exists():
        print(f"下载 {url}", flush=True)
        urllib.request.urlretrieve(url, dst)
    got = hashlib.sha256(dst.read_bytes()).hexdigest()
    if got != expected:
        die(f"包哈希不符：期望 {expected}，实际 {got}")
    print(f"包校验通过：{dst.stat().st_size} 字节", flush=True)
    return dst


def extract(package):
    try:
        try:
            import py7zr
        except ImportError:
            # 本机隔离安装目录；不写进项目依赖，避免污染 App 构建
            sys.path.insert(0, os.environ.get("CAMIMG_PY7ZR", "/tmp/camimg-ai/pylibs"))
            import py7zr
    except ImportError:
        die("缺少 py7zr：pip install py7zr")
    with py7zr.SevenZipFile(package, "r") as z:
        z.extractall(WORK)
    # 归档里的权限是 000，必须修正后才能读
    for p in WORK.rglob("*"):
        p.chmod(0o600 if p.is_file() else 0o700)
    onnx = WORK / "utnet2_bayer_dark_loss_10k_fp16.onnx"
    if not onnx.exists():
        die(f"包里没有 {onnx.name}")
    inv = json.loads((WORK / "package-inventory.json").read_text())
    for entry in inv["files"]:
        p = WORK / entry["path"]
        if not p.exists() or hashlib.sha256(p.read_bytes()).hexdigest() != entry["sha256"]:
            die(f"清单校验失败：{entry['path']}")
    print(f"清单校验通过：{len(inv['files'])} 个文件", flush=True)
    return onnx


def target_model_dir():
    home = Path.home()
    candidates = [
        home / "Library/Containers/com.camimg.camimg/Data/Library/Application Support" / MODEL_DIR_NAME,
        home / "Library/Application Support" / MODEL_DIR_NAME,
    ]
    for c in candidates:
        if c.parent.exists():
            return c
    return candidates[0]


def convert_tile(onnx_path, side):
    try:
        sys.path.insert(0, os.environ.get("CAMIMG_ONNX2TORCH", "/tmp/camimg-ai/onnx2torch_lib"))
        import numpy as np
        import torch
        import torch.nn as nn
        import coremltools as ct
        from onnx2torch import convert
    except ImportError as e:
        die(f"缺少转换依赖 {e.name}：pip install onnx2torch coremltools onnx")

    print(f"转换 tile={side}", flush=True)
    onnx_model = convert(str(onnx_path)).eval()

    class Fp32Wrap(nn.Module):
        def __init__(self, m):
            super().__init__()
            self.m = m.float()

        def forward(self, x):
            return self.m(x.float())

    wrapped = Fp32Wrap(onnx_model).eval()
    dummy = torch.randn(1, 4, side, side, dtype=torch.float32)
    traced = torch.jit.trace(wrapped, dummy)
    del onnx_model, wrapped

    mlmodel = ct.convert(
        traced,
        source="pytorch",
        inputs=[ct.TensorType(name="input", shape=(1, 4, side, side))],
        minimum_deployment_target=ct.target.macOS13,
        convert_to="mlprogram",
        compute_precision=ct.precision.FLOAT16,
    )
    pkg = WORK / f"utnet2_{side}.mlpackage"
    if pkg.exists():
        shutil.rmtree(pkg)
    mlmodel.save(str(pkg))
    compiled = WORK / f"utnet2_{side}.mlmodelc"
    if compiled.exists():
        shutil.rmtree(compiled)
    os.system(f'xcrun coremlc compile "{pkg}" "{WORK}" >/dev/null 2>&1')
    if not compiled.exists():
        die(f"编译失败：{compiled}")
    print(f"  生成 {compiled}", flush=True)
    return compiled


def install(compiled, model_dir):
    model_dir.mkdir(parents=True, exist_ok=True)
    target = model_dir / compiled.name
    if target.exists():
        shutil.rmtree(target)
    shutil.copytree(compiled, target)
    print(f"  内置 {target}", flush=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tiles", nargs="+", type=int, default=[512, 768, 1024])
    args = ap.parse_args()
    for side in args.tiles:
        if side < 256 or side % 16 != 0:
            die(f"tile {side} 不合法：必须 >=256 且为 16 的倍数")

    WORK.mkdir(parents=True, exist_ok=True)
    artifact = find_package()
    package = download_and_verify(artifact)
    onnx_path = extract(package)
    model_dir = target_model_dir()
    print(f"模型目录：{model_dir}", flush=True)
    for side in args.tiles:
        compiled = convert_tile(onnx_path, side)
        install(compiled, model_dir)
    print("完成。模型不进 git，只在本机沙箱目录。", flush=True)


if __name__ == "__main__":
    main()
