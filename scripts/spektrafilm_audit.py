#!/usr/bin/env python3
"""巡检：上游 spektrafilm 的模型层有没有跑到 CamImg 的引擎前面。

用法（在项目根目录）：

    python3 scripts/spektrafilm_audit.py             # 巡检，有未落地就退出码 1
    python3 scripts/spektrafilm_audit.py --json      # 机器可读
    python3 scripts/spektrafilm_audit.py --self-test # 自测判据（会红才会绿）
    python3 scripts/spektrafilm_audit.py --update-baseline   # 认下当前 HEAD

它在查什么
----------
上游同一个仓库里放着三样东西：光谱模型、GUI、LUT 烘焙器。只有第一样
会改像素。所以第一步先按路径分类，第二步只审「模型类」提交：把该提交
新增的**函数名 / 类名 / 赋值目标 / 带小数的常量**抓出来，逐条到
`refs/spektra/main/engine/src`（C++ 引擎与着色器）里找。找得到 = 这条改动
引擎里已经有了；找不到 = 上游又往前走了一步，得读 Python 差异、改 C++、
重编 .so。

判据的边界
----------
这是一条**绊线**，不是等价性证明：它挡的是「上游加了新公式/新常量而我们
没跟」；挡不住「同一个公式两边写法不同、算出来差一点点」。后者的判据是
真机 A/B 与 `scripts/verify_spektrafilm.py` 的数据对账，两样都要有。

只读本地，不联网。
"""

import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
UPSTREAM = os.path.join(ROOT, "refs", "spektrafilm-upstream")
ENGINE_SRC = os.path.join(ROOT, "refs", "spektra", "main", "engine", "src")
BASELINE = os.path.join(ROOT, "refs", "spektrafilm-baseline.json")
ALLOWLIST = os.path.join(ROOT, "refs", "spektrafilm-audit-allow.json")

ENGINE_SUFFIXES = (".cpp", ".hpp", ".h", ".comp", ".glsl", ".metal", ".c")

# 会改像素的路径。`utils/` 里除了 lut.py 都是模型侧（locus、上采样、色域压缩）。
ENGINE_PATHS = (
    "src/spektrafilm/model/",
    "src/spektrafilm/runtime/stages/",
    "src/spektrafilm/runtime/process.py",
    "src/spektrafilm/runtime/pipeline.py",
    "src/spektrafilm/runtime/params_builder.py",
    "src/spektrafilm/runtime/services/",
    "src/spektrafilm/utils/",
)
ENGINE_EXCLUDE = ("src/spektrafilm/utils/lut.py",)

LUT_PATHS = ("src/spektrafilm_lut_creator/",)
GUI_PATHS = ("src/spektrafilm_gui/",)
DATA_PATHS = ("src/spektrafilm/data/",)

# 上游模块 → 引擎里的落脚点，只用来在报告里给出「该去哪儿改」。
MODULE_HINT = {
    "model/develop.py": "core/curves.cpp",
    "model/density_curves.py": "core/curves.cpp",
    "model/couplers.py": "core/curves.cpp",
    "model/diffusion.py": "core/diffusion_psf.cpp",
    "model/grain.py": "core/params.cpp + shaders/vulkan/spk_grain_*.comp",
    "model/glare.py": "core/params.cpp + shaders/vulkan/spk_glare_add.comp",
    "model/illuminants.py": "core/spectral.cpp",
    "model/color_filters.py": "core/camera_filters.hpp",
    "model/stocks.py": "core/profile.cpp",
    "model/parametric.py": "core/profile.cpp",
    "utils/morph_curves.py": "core/curves.cpp",
    "utils/gamut_compression.py": "core/cam16.cpp + shaders/vulkan/spk_cam16ucs_compress.comp",
    "utils/spectral_upsampling.py": "core/hanatos.cpp",
    "utils/autoexposure.py": "pipeline/pipeline.cpp",
    "utils/crop_resize.py": "pipeline/pipeline.cpp (geometry)",
    "utils/gamut_compression.py:input": "core/hanatos.cpp",
    "runtime/stages/filming.py": "pipeline/pipeline.cpp",
    "runtime/stages/printing.py": "pipeline/pipeline.cpp",
    "runtime/stages/scanning.py": "pipeline/pipeline.cpp",
    "runtime/process.py": "pipeline/pipeline.cpp",
}

# 抓出来的名字里，这些太常见，C++ 里必然有，留着只会把绊线放松。
STOP = set("""
self cls args kwargs numpy numba scipy dtype shape axis axes true false none bool int float
str list dict tuple set len min max sum abs exp log pow sqrt clip where zeros ones empty
copy astype reshape transpose squeeze expand_dims concatenate stack array asarray
print range zip enumerate open path join dirname basename exists makedirs
value values name names params param data result results output outputs input inputs
width height size count index offset start stop step total scale amount active mode type
state init main test tests append extend insert pop keys items get setdefault
""".split())


class Finding:
    def __init__(self, commit, subject, date):
        self.commit = commit
        self.subject = subject
        self.date = date
        self.files = []
        self.markers = []      # (kind, token)
        self.landed = []
        self.acked = []        # 引擎里没有，但审查过、判定不影响像素
        self.missing = []


def run(args, cwd=None):
    p = subprocess.run(args, cwd=cwd, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, text=True)
    if p.returncode != 0:
        raise SystemExit("命令失败 %s\n%s" % (" ".join(args), p.stderr.strip()))
    return p.stdout


def classify(path):
    """一条路径属于哪一类。engine 之外的一律不改像素。"""
    for p in ENGINE_EXCLUDE:
        if path.startswith(p):
            return "lut"
    for p in ENGINE_PATHS:
        if path.startswith(p):
            return "engine"
    if path.startswith(LUT_PATHS):
        return "lut"
    if path.startswith(GUI_PATHS):
        return "gui"
    if path.startswith(DATA_PATHS):
        return "data"
    return "docs"


ASSIGN_TYPED = re.compile(r"^\s*([A-Za-z_][A-Za-z0-9_]*)\s*:\s*[^=]+=")
ASSIGN_CONST = re.compile(r"^\s*([A-Z][A-Z0-9_]{3,})\s*=")
DEF = re.compile(r"^\s*(?:def|class)\s+([A-Za-z_][A-Za-z0-9_]*)")
NUM = re.compile(r"(?<![A-Za-z0-9_.])(\d+\.\d{2,})(?![0-9])")


def markers(diff_text):
    """从 unified diff 的新增行里抓「这条改动引入了什么新东西」。

    只认三样，别的都不算：数据类型字段（参数面的名字与默认值）、模块级常量
    （大写）、函数/类名（一个算法单元）。**局部变量不算**——改名一个
    `n_particles_per_pixel` 不改变任何像素，把它算进来只会让绊线一直红。
    """
    out = []
    for line in diff_text.splitlines():
        if not line.startswith("+") or line.startswith("+++"):
            continue
        body = line[1:]
        # 注释、文档串里的话不是代码，抽出来的词会让绊线失效。
        stripped = body.strip()
        if stripped.startswith("#") or stripped.startswith('"""') or stripped.startswith("'''"):
            continue
        for pattern in (DEF, ASSIGN_TYPED, ASSIGN_CONST):
            m = pattern.match(body)
            if not m:
                continue
            tok = m.group(1)
            if len(tok) >= 4 and tok.lower() not in STOP:
                out.append(("name", tok))
        for num in NUM.findall(body):
            out.append(("const", num))
    # 去重但保序
    seen = set()
    uniq = []
    for kind, tok in out:
        if tok not in seen:
            seen.add(tok)
            uniq.append((kind, tok))
    return uniq


def engine_corpus():
    chunks = []
    for base, _dirs, files in os.walk(ENGINE_SRC):
        for f in files:
            if f.endswith(ENGINE_SUFFIXES):
                try:
                    with open(os.path.join(base, f), "r", errors="ignore") as fh:
                        chunks.append(fh.read())
                except OSError:
                    pass
    return "\n".join(chunks)


def load_allow():
    """审查放行表：引擎里没有、但已确认不影响像素的上游符号。"""
    if not os.path.exists(ALLOWLIST):
        return {}
    with open(ALLOWLIST, "r") as fh:
        return json.load(fh).get("symbols", {})


def split_markers(mk, corpus, allow):
    """一遍过：落地的、审查放行的、真缺的。"""
    landed, acked, missing = [], [], []
    for kind, tok in mk:
        if tok in corpus:
            landed.append(tok)
        elif tok in allow:
            acked.append(tok)
        else:
            missing.append((kind, tok))
    return landed, acked, missing


def audit_range(repo, base, head, corpus, allow):
    commits = run(["git", "log", "--pretty=%H%x1f%ad%x1f%s", "--date=short",
                   "%s..%s" % (base, head)], cwd=repo).strip().splitlines()
    findings = []
    buckets = {"engine": 0, "lut": 0, "gui": 0, "data": 0, "docs": 0}
    for row in commits:
        sha, date, subject = row.split("\x1f", 2)
        files = run(["git", "show", "--name-only", "--pretty=format:", sha], cwd=repo)
        files = [f for f in files.strip().splitlines() if f]
        kinds = {classify(f) for f in files}
        # 一个提交里只要有一个引擎文件就算「模型类」，其余归类跟着它最多的那类走
        if "engine" in kinds:
            f = Finding(sha, subject, date)
            f.files = [x for x in files if classify(x) == "engine"]
            diff = run(["git", "show", "--unified=0", "--pretty=format:", sha,
                        "--"] + f.files, cwd=repo)
            f.markers = markers(diff)
            f.landed, f.acked, f.missing = split_markers(f.markers, corpus, allow)
            findings.append(f)
            buckets["engine"] += 1
        elif "lut" in kinds:
            buckets["lut"] += 1
        elif "gui" in kinds:
            buckets["gui"] += 1
        elif "data" in kinds:
            buckets["data"] += 1
        else:
            buckets["docs"] += 1
    return findings, buckets, len(commits)


def hint_for(paths):
    out = set()
    for p in paths:
        short = p.replace("src/spektrafilm/", "")
        for key, where in MODULE_HINT.items():
            if short == key:
                out.add(where)
    return sorted(out)


def report(findings, buckets, ncommits, base, head, corpus_size, as_json):
    miss = sum(len(f.missing) for f in findings)
    acked = sum(len(f.acked) for f in findings)
    payload = {
        "baseline": base[:7],
        "head": head[:7],
        "new_commits": ncommits,
        "buckets": buckets,
        "engine_commits": [
            {
                "commit": f.commit[:7], "date": f.date, "subject": f.subject,
                "files": f.files,
                "checked": len(f.markers), "landed": len(f.landed),
                "acked": f.acked,
                "missing": [t for _k, t in f.missing],
                "hint": hint_for(f.files),
            } for f in findings
        ],
        "acked_total": acked,
        "missing_total": miss,
        "ok": miss == 0,
    }
    if as_json:
        print(json.dumps(payload, ensure_ascii=False, indent=2))
        return 1 if miss else 0

    print("上游追新巡检 · 基线 %s · HEAD %s" % (base[:7], head[:7]))
    print("  新提交 %d 个：模型 %d · LUT %d · GUI %d · 数据 %d · 文档/测试 %d"
          % (ncommits, buckets["engine"], buckets["lut"], buckets["gui"],
             buckets["data"], buckets["docs"]))
    print("  引擎源码 %d 字符，用来比对「这个名字/数有没有落进 C++」" % corpus_size)
    if not findings:
        print("\n模型类提交 0 个 → 上游没有动像素，无需改引擎。")
    for f in findings:
        head_line = "%s %s %s" % (f.commit[:7], f.date, f.subject)
        if not f.missing:
            print("\n  ✔ %s" % head_line)
            if f.markers:
                print("      抽查 %d 个标记：落地 %d · 审查放行 %d；改动 %d 个文件"
                      % (len(f.markers), len(f.landed), len(f.acked), len(f.files)))
            else:
                print("      改动不含新符号或常量（纯胶水/注释）；改动 %d 个文件" % len(f.files))
        else:
            print("\n  ✘ %s" % head_line)
            print("      抽查 %d 个标记：落地 %d · 审查放行 %d · 未落地 %d"
                  % (len(f.markers), len(f.landed), len(f.acked), len(f.missing)))
            for kind, tok in f.missing:
                label = "常量" if kind == "const" else "符号"
                print("        - %s %s" % (label, tok))
            hints = hint_for(f.files)
            if hints:
                print("      该看：%s" % " / ".join(hints))
    print()
    if miss:
        print("结论：上游模型层比引擎新 %d 处。读 Python 差异 → 改 C++ → 重编 .so；"
              "若确认与像素无关，写进 refs/spektrafilm-audit-allow.json 并写理由。" % miss)
        return 1
    print("结论：模型层与上游齐平（0 处未落地，%d 处已审查放行）。" % acked)
    return 0


def load_baseline():
    with open(BASELINE, "r") as fh:
        return json.load(fh)


def save_baseline(head, subject):
    data = load_baseline()
    data["baseline_commit"] = head
    commit_date = run(["git", "log", "-1", "--pretty=%ad", "--date=short", head],
                      cwd=UPSTREAM).strip()
    data["baseline_date"] = commit_date
    data["baseline_subject"] = subject
    with open(BASELINE, "w") as fh:
        json.dump(data, fh, ensure_ascii=False, indent=2)
        fh.write("\n")
    print("基线已更新到 %s（%s）" % (head[:7], subject))


def self_test():
    """判据自测：该红的必须红，该绿的必须绿。"""
    corpus = engine_corpus()
    ok = True

    def check(label, cond):
        nonlocal ok
        print("  %s %s" % ("✔" if cond else "✘", label))
        ok = ok and cond

    # 1. 模型类 + 引擎里没有的常量/符号 → 必须报出来
    d1 = """@@ -1,0 +2,2 @@
+PLATEAU_GAIN_ALPHA = 1.234567
+def zenith_correction_um(pixel_size_um):
"""
    m1 = markers(d1)
    check("新常量与新函数名都被抓到", ("const", "1.234567") in m1 and ("name", "zenith_correction_um") in m1)
    check("引擎里没有 → 判为待落地", any(t not in corpus for _k, t in m1))
    check("model/grain.py 归为模型类", classify("src/spektrafilm/model/grain.py") == "engine")
    check("LUT 烘焙器归为 LUT 类", classify("src/spektrafilm_lut_creator/bundles.py") == "lut")
    check("Qt 界面归为 GUI 类", classify("src/spektrafilm_gui/param_manifest.py") == "gui")

    # 2. 已经落地的符号 → 必须判绿（引擎里确实有 developer_exhaustion）
    d2 = "@@ -1,0 +2,1 @@\n+    developer_exhaustion: float = 0.0\n"
    m2 = markers(d2)
    check("已落地的字段判为绿", ("name", "developer_exhaustion") in m2 and "developer_exhaustion" in corpus)

    # 3. 注释与文档串不参与抽取（否则绊线被散文稀释）
    d3 = "@@ -1,0 +2,2 @@\n+    # this comment mentions ketering_plateau_scale 3.14159\n+    \"\"\"docstring with zzz_unique_token_qq\"\"\"\n"
    check("注释/文档串不产生标记", markers(d3) == [])

    # 4. 常见名不产生标记（self / value 这类到处都是，留着只会假绿）
    d4 = "@@ -1,0 +2,1 @@\n+    value = self.data\n"
    check("常见名被过滤", markers(d4) == [])

    # 5. 局部变量不算标记：上游把 grain.py 的 agx_* 改名时动过这种名字，
    #    但改个局部名不动任何像素，算进来会让绊线永远红。
    d5 = "@@ -1,0 +2,2 @@\n+    n_particles_per_pixel = pixel_area_um2 / area\n+    particle_area_um2_layers = area * 2\n"
    check("局部变量不算标记", markers(d5) == [])

    # 6. 审查放行表：写进去的符号不再算「未落地」，但仍单独计数
    landed, acked, missing = split_markers(
        [("name", "zenith_correction_um")], corpus,
        {"zenith_correction_um": {"reason": "自测"}})
    check("放行表里的符号 → 放行而非未落地", not missing and acked == ["zenith_correction_um"])
    landed, acked, missing = split_markers(
        [("name", "zenith_correction_um")], corpus, {})
    check("不在放行表里 → 仍然报未落地", len(missing) == 1 and not acked)

    print()
    print("自测%s" % ("通过" if ok else "失败"))
    return 0 if ok else 1


def main():
    args = sys.argv[1:]
    if "--self-test" in args:
        return self_test()
    if not os.path.isdir(UPSTREAM):
        raise SystemExit("缺上游存档（巡检要读提交历史，快照不够）：先跑 "
                         "scripts/fetch_upstream.sh")
    if not os.path.isdir(ENGINE_SRC):
        raise SystemExit("缺引擎源码：%s" % ENGINE_SRC)

    data = load_baseline()
    head = run(["git", "rev-parse", "HEAD"], cwd=UPSTREAM).strip()
    if "--update-baseline" in args:
        subject = run(["git", "log", "-1", "--pretty=%s", head], cwd=UPSTREAM).strip()
        save_baseline(head, subject)
        return 0

    base = data["baseline_commit"]
    if "--baseline" in args:
        base = args[args.index("--baseline") + 1]

    if "--diff-file" in args:
        # 拿一份手写的 diff 当「一个还没跟上的模型提交」来审，用来演示红/绿。
        path = args[args.index("--diff-file") + 1]
        with open(path, "r") as fh:
            diff = fh.read()
        corpus = engine_corpus()
        f = Finding("(diff-file)", os.path.basename(path), "-")
        f.files = ["src/spektrafilm/model/grain.py"]
        f.markers = markers(diff)
        f.landed, f.acked, f.missing = split_markers(f.markers, corpus, load_allow())
        miss = len(f.missing)
        print("diff 巡检 · 抽查 %d 个标记 · 已落地 %d · 放行 %d · 未落地 %d"
              % (len(f.markers), len(f.landed), len(f.acked), miss))
        for kind, tok in f.missing:
            print("  - %s %s" % ("常量" if kind == "const" else "符号", tok))
        return 1 if miss else 0

    corpus = engine_corpus()
    findings, buckets, n = audit_range(UPSTREAM, base, head, corpus, load_allow())
    return report(findings, buckets, n, base, head, len(corpus), "--json" in args)


if __name__ == "__main__":
    sys.exit(main())
