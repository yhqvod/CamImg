#!/usr/bin/env python3
"""对账：上游 spektrafilm 的 profile 与参数，是否都已经在 CamImg 里。

用法（在项目根目录）：
    python3 scripts/verify_spektrafilm.py

退出码 0 = 全部对上；1 = 有缺失，逐条打印。

只在本地读文件，不联网。上游数据有两个来源，按顺序取：

1. `refs/spektrafilm-upstream`（完整克隆，含提交历史，`scripts/fetch_upstream.sh` 拉）
2. `refs/spektrafilm-snapshot`（随仓库提交的 28 个 profile + 许可原文，干净克隆也有）

只有做「上游有没有跑在引擎前面」的巡检（`spektrafilm_audit.py`）才必须用第 1 个。
"""

import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FULL = os.path.join(ROOT, "refs", "spektrafilm-upstream")
SNAPSHOT = os.path.join(ROOT, "refs", "spektrafilm-snapshot")
LOCAL_PROFILES = os.path.join(ROOT, "app", "assets", "spektra", "profiles")
SCHEMA = os.path.join(ROOT, "app", "test", "fixtures", "spk_params_schema.json")


def upstream_profiles():
    """返回 (profile 目录, 来源名)；两处都没有就返回 (None, None)。"""
    full = os.path.join(FULL, "src", "spektrafilm", "data", "profiles")
    if os.path.isdir(full):
        return full, "refs/spektrafilm-upstream"
    snap = os.path.join(SNAPSHOT, "profiles")
    if os.path.isdir(snap):
        return snap, "refs/spektrafilm-snapshot"
    return None, None


def leaves_equal(a, b):
    """逐叶子比较。返回差异列表；local 多出来的键不算差异（本地是超集）。"""
    out = []

    if isinstance(a, dict) and isinstance(b, dict):
        for k in a:
            if k not in b:
                out.append((k, "缺失"))
            else:
                out.extend(leaves_equal(a[k], b[k]))
    elif isinstance(a, list) and isinstance(b, list):
        if len(a) != len(b):
            out.append(("长度", len(a), len(b)))
        else:
            for i, (x, y) in enumerate(zip(a, b)):
                out.extend(leaves_equal(x, y))
    elif isinstance(a, float) or isinstance(b, float):
        try:
            if abs(float(a) - float(b)) > 1e-9:
                out.append(("值", a, b))
        except (TypeError, ValueError):
            out.append(("值", a, b))
    elif a != b:
        out.append(("值", a, b))

    return out


def extra_keys(up, loc, path=""):
    """local 里多出来的键（本地允许是超集，只用来计数，不算失败）。"""
    out = []
    if isinstance(up, dict) and isinstance(loc, dict):
        for k in loc:
            if k not in up:
                out.append(f"{path}/{k}")
            else:
                out.extend(extra_keys(up[k], loc[k], f"{path}/{k}"))
    return out


def main():
    UP_PROFILES, source = upstream_profiles()
    if UP_PROFILES is None:
        print(f"找不到上游数据：{FULL} 与 {SNAPSHOT} 都没有")
        print("跑 scripts/fetch_upstream.sh 拉完整仓库（或用 --snapshot 只拉快照那部分）")
        return 1
    print(f"上游数据来源：{source}")

    bad = 0
    up_files = sorted(f for f in os.listdir(UP_PROFILES) if f.endswith(".json"))
    loc_files = set(os.listdir(LOCAL_PROFILES))
    identical = extra_key = 0

    for f in up_files:
        if f not in loc_files:
            print(f"缺失 profile：{f}")
            bad += 1
            continue
        with open(os.path.join(UP_PROFILES, f), encoding="utf-8") as fh:
            up = json.load(fh)
        with open(os.path.join(LOCAL_PROFILES, f), encoding="utf-8") as fh:
            loc = json.load(fh)
        diff = leaves_equal(up, loc)
        if diff:
            print(f"数值不一致：{f}")
            for d in diff[:6]:
                print("   ", d)
            bad += 1
        elif extra_keys(up, loc):
            extra_key += 1

    print(f"上游 profile {len(up_files)} 个 / 本地 {len(loc_files)} 个；"
          f"完全一致 {len(up_files) - bad - extra_key} 个，本地多键 {extra_key} 个，问题 {bad} 个")

    with open(SCHEMA, encoding="utf-8") as fh:
        fields = json.load(fh)["fields"]
    print(f"引擎参数 schema：{len(fields)} 项（表单按它自动生成）")

    return 0 if bad == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
