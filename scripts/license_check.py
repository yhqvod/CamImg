#!/usr/bin/env python3
"""合规体检：分发二进制之前，签名、许可、改动记录是不是都还在。

用法（在项目根目录）：

    python3 scripts/license_check.py

退出码 0 = 可以发；1 = 有硬伤，逐条打印。

它查的是「会被判不合规」的那几件事，不是文风：

1. `LICENSE` 是 GPL-3.0 全文，且与包内的 `assets/legal/GPL-3.0.txt` 一致；
2. `NOTICE.md` 点到了真正的上游（SpektraLab、spektrafilm、安卓移植的 commit），
   并且两个作者名、两个许可标识都在；
3. 包内 `NOTICE.md` 与根目录那一份逐字节一致（两份漂移过就说明有人只改了一边）；
4. `LICENSE-SPEKTRAFILM.txt` 与上游原文逐字节一致——这份文件上游要求"不要修改"；
5. `pubspec.yaml` 真的把 `assets/legal/` 打进了包，`licenses_page.dart` 真的引用
   了这四份文件，源码地址不是占位符且与 README 一致；
6. `README.md` 有「获取源码」一节（GPL-3.0 §6 的落点）；
7. **`assets/legal/CHANGELOG.txt` 列出的被改动 profile，与逐字段比对实际算出来的
   完全一致**——改了数据忘了记，这条会红；
8. **引擎源码真的改了却没写进 `docs/source-disclosure.md`**（GPL §5）——拿上游克隆的
   `git status` 对，改过的文件名必须出现在披露文档里。

只读本地，不联网。
"""

import hashlib
import json
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "app")
LEGAL = os.path.join(APP, "assets", "legal")
FULL_UPSTREAM = os.path.join(ROOT, "refs", "spektrafilm-upstream")
SNAPSHOT = os.path.join(ROOT, "refs", "spektrafilm-snapshot")
LOCAL_PROFILES = os.path.join(APP, "assets", "spektra", "profiles")
LICENSE_PAGE = os.path.join(APP, "lib", "pages", "licenses_page.dart")


def upstream_file(rel, subdir=None):
    """上游某个文件：优先完整克隆，其次随仓库提交的快照。

    干净克隆里没有 88 MB 的完整上游仓库，但快照里恰有对账要用的 28 个 profile
    与许可原文——所以这两条检查在干净克隆上也咬得住，不会变成「缺文件就跳过」。
    """
    full = os.path.join(FULL_UPSTREAM, rel)
    if os.path.exists(full):
        return full
    if subdir:
        snap = os.path.join(SNAPSHOT, subdir, os.path.basename(rel))
        if os.path.exists(snap):
            return snap
    snap = os.path.join(SNAPSHOT, os.path.basename(rel))
    return snap if os.path.exists(snap) else None


def upstream_profiles():
    """返回 (profile 目录, 来源名)；两处都没有就 (None, None)。"""
    full = os.path.join(FULL_UPSTREAM, "src", "spektrafilm", "data", "profiles")
    if os.path.isdir(full):
        return full, "refs/spektrafilm-upstream"
    snap = os.path.join(SNAPSHOT, "profiles")
    if os.path.isdir(snap):
        return snap, "refs/spektrafilm-snapshot"
    return None, None

LEGAL_ASSETS = ("NOTICE.md", "GPL-3.0.txt", "LICENSE-SPEKTRAFILM.txt", "CHANGELOG.txt")

# NOTICE 里必须出现的东西：(说明, 字符串)
NOTICE_NEEDS = [
    ("SpektraLab 仓库地址", "JamesQiu2005/SpektraLab"),
    ("spektrafilm 仓库地址", "andreavolpato/spektrafilm"),
    ("安卓移植的 commit", "445e314"),
    ("GPL 标识", "GPL-3.0-or-later"),
    ("CC BY-SA 标识", "CC BY-SA 4.0"),
    ("spektrafilm 作者", "Andrea Volpato"),
    ("SpektraLab 作者", "Hanze Qiu"),
    ("获取源码的指向", "README.md"),
]

PLACEHOLDERS = ("your-account", "yourname", "example.com", "<待填", "TODO")

problems = []


def fail(msg):
    problems.append(msg)


def read(path):
    with open(path, "r", errors="ignore") as fh:
        return fh.read()


def digest(path):
    with open(path, "rb") as fh:
        return hashlib.sha256(fh.read()).hexdigest()


def profile_diffs():
    """逐字段比对上游 28 个 profile，返回（数值有差异的, 只多了键的）。"""
    changed, extra = [], []
    up_profiles, source = upstream_profiles()
    if up_profiles is None:
        fail("找不到上游 profile（refs/spektrafilm-upstream 与 refs/spektrafilm-snapshot 都没有）")
        return changed, extra
    for name in sorted(os.listdir(up_profiles)):
        if not name.endswith(".json"):
            continue
        local = os.path.join(LOCAL_PROFILES, name)
        if not os.path.exists(local):
            fail("上游 profile 缺失于包内：%s" % name)
            continue
        up = json.load(open(os.path.join(up_profiles, name)))
        lo = json.load(open(local))
        diffs, extras = [], []

        def walk(a, b, path=""):
            if isinstance(a, dict) and isinstance(b, dict):
                for k in b:
                    if k not in a:
                        extras.append(path + "/" + k)
                    else:
                        walk(a[k], b[k], path + "/" + k)
                for k in a:
                    if k not in b:
                        diffs.append(path + "/" + k + " 缺失")
            elif isinstance(a, list) and isinstance(b, list):
                if len(a) != len(b):
                    diffs.append("%s 长度不同" % path)
                else:
                    for i, (x, y) in enumerate(zip(a, b)):
                        walk(x, y, "%s[%d]" % (path, i))
            else:
                try:
                    if abs(float(a) - float(b)) > 1e-9:
                        diffs.append("%s 值 %r → %r" % (path, a, b))
                except (TypeError, ValueError):
                    if a != b:
                        diffs.append(path + " 值不同")

        walk(up, lo)
        if diffs:
            changed.append((name, diffs))
        elif extras:
            extra.append((name, extras))
    return changed, extra


def main():
    # 1. GPL 全文
    root_license = os.path.join(ROOT, "LICENSE")
    packaged_gpl = os.path.join(LEGAL, "GPL-3.0.txt")
    for p, label in ((root_license, "LICENSE"), (packaged_gpl, "assets/legal/GPL-3.0.txt")):
        if not os.path.exists(p):
            fail("缺 GPL 全文：%s" % label)
            continue
        text = read(p)
        if "GNU GENERAL PUBLIC LICENSE" not in text or "Version 3" not in text:
            fail("%s 不像 GPL-3.0 全文" % label)
    if os.path.exists(root_license) and os.path.exists(packaged_gpl):
        if digest(root_license) != digest(packaged_gpl):
            fail("LICENSE 与包内 GPL-3.0.txt 不一致（同一份文件漂成了两份）")

    # 2. NOTICE 署名
    notice = os.path.join(ROOT, "NOTICE.md")
    if not os.path.exists(notice):
        fail("缺 NOTICE.md")
    else:
        text = read(notice)
        for label, needle in NOTICE_NEEDS:
            if needle not in text:
                fail("NOTICE.md 缺%s（找不到 %r）" % (label, needle))

    # 3. 包内 NOTICE 与根目录一致
    pkg_notice = os.path.join(LEGAL, "NOTICE.md")
    if not os.path.exists(pkg_notice):
        fail("缺 assets/legal/NOTICE.md")
    elif os.path.exists(notice) and digest(notice) != digest(pkg_notice):
        fail("根 NOTICE.md 与 assets/legal/NOTICE.md 不一致（只改了一边）")

    # 4. spektrafilm 许可不得修改
    up_lic = upstream_file("SPEKTRAFILM_LICENSE.txt")
    our_lic = os.path.join(LEGAL, "LICENSE-SPEKTRAFILM.txt")
    if up_lic is None:
        fail("找不到上游许可原文（refs/spektrafilm-upstream 与 refs/spektrafilm-snapshot 都没有）")
    elif not os.path.exists(our_lic):
        fail("缺 assets/legal/LICENSE-SPEKTRAFILM.txt")
    elif digest(up_lic) != digest(our_lic):
        fail("LICENSE-SPEKTRAFILM.txt 与上游原文不一致——这份文件上游要求原样保留")

    # 5. 打包与界面
    pubspec = read(os.path.join(APP, "pubspec.yaml"))
    if "assets/legal/" not in pubspec:
        fail("pubspec.yaml 没有声明 assets/legal/（文件在磁盘上但没进包）")
    page = read(LICENSE_PAGE) if os.path.exists(LICENSE_PAGE) else ""
    if not page:
        fail("缺 lib/pages/licenses_page.dart")
    for name in LEGAL_ASSETS:
        if "assets/legal/%s" % name not in page:
            fail("许可页没有引用 assets/legal/%s" % name)
    for path in LEGAL_ASSETS:
        if not os.path.exists(os.path.join(LEGAL, path)):
            fail("缺 assets/legal/%s" % path)

    # 6. 源码地址：许可页、README 两边都要有，且不能是占位符
    readme = os.path.join(ROOT, "README.md")
    if not os.path.exists(readme):
        fail("缺 README.md（GPL §6 的源码获取方式没地方写）")
        url = None
    else:
        text = read(readme)
        if "获取源码" not in text:
            fail("README.md 没有「获取源码」一节")
        urls = [u for u in _urls(page) if u.startswith("http")]
        url = urls[0] if urls else None
        if url is None:
            fail("许可页里没有 http 源码地址")
        else:
            if any(p in url for p in PLACEHOLDERS):
                fail("源码地址仍是占位符（%s）。公开仓库后把许可页与 README 两处一起改掉。" % url)
            if url not in text:
                fail("许可页的源码地址（%s）没在 README 里出现" % url)

    # 7. 改动记录与实际差异一致
    changelog = os.path.join(LEGAL, "CHANGELOG.txt")
    if not os.path.exists(changelog):
        fail("缺 assets/legal/CHANGELOG.txt（改过 profile 就必须有）")
    else:
        changelog_text = read(changelog)
        changed, _extra = profile_diffs()
        for name, diffs in changed:
            fail("profile 数值被改动却仍按原样分发：%s（%s）" % (name, diffs[0]))
        for name, _extras in _extra:
            if name not in changelog_text:
                fail("profile 已改动但 CHANGELOG.txt 没记：%s" % name)
        listed = set()
        for token in changelog_text.split():
            if token.endswith(".json"):
                listed.add(token.strip("\"'`,；。"))
        actual = {name for name, _ in _extra}
        for name in listed - actual:
            fail("CHANGELOG.txt 列了但实际没有改动：%s（记录过期）" % name)

    # 8. 改动披露文档
    disclosure = os.path.join(ROOT, "docs", "source-disclosure.md")
    disclosure_text = read(disclosure) if os.path.exists(disclosure) else ""
    if not disclosure_text:
        fail("缺 docs/source-disclosure.md（GPL §5 的改动说明）")
    elif "android-wrap" not in disclosure_text:
        fail("docs/source-disclosure.md 没有提到我们对引擎做的包装")

    # 9. 引擎源码真的改了，就必须在披露文档里点名——「文档说零改动、源码其实改了」
    #    是最容易发生也最贵的一种漂移（GPL §5 要求注明改动）。
    #    上游克隆的 .git 被挪到 refs/.upstream-git/ 才允许把引擎源码当普通文件发布，
    #    所以这里用 --git-dir + --work-tree 指回去；两处任一缺失就跳过。
    engine_git = os.path.join(ROOT, "refs", ".upstream-git", "spektra-main.git")
    engine_tree = os.path.join(ROOT, "refs", "spektra", "main")
    if os.path.isdir(engine_git) and os.path.isdir(engine_tree):
        dirty = subprocess.run(
            ["git", "--git-dir", engine_git, "--work-tree", engine_tree,
             "status", "--porcelain", "--", "engine"],
            capture_output=True, text=True,
        ).stdout
        for line in dirty.splitlines():
            path = line[3:].strip().strip('"')
            name = os.path.basename(path)
            if not name:
                continue
            if disclosure_text and name in disclosure_text:
                continue
            fail("引擎源码 %s 有改动，但 docs/source-disclosure.md 没记（GPL §5）" % name)

    if problems:
        print("合规体检：%d 处硬伤" % len(problems))
        for p in problems:
            print("  ✘ %s" % p)
        return 1
    print("合规体检：通过（署名齐 · 许可原文未改 · 打包与许可页一致 · 改动记录与实际相符）")
    return 0


def _urls(text):
    import re

    return re.findall(r"https?://[^\s'\"<>)]+", text)


if __name__ == "__main__":
    sys.exit(main())
