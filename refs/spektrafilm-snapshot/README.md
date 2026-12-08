# 上游快照（随仓库提交，5.6 MB）

只放「**在对账时真的会被读到**」的那部分上游文件，目的是让一个干净的 `git clone`
不必再拉 88 MB 的完整上游历史，也能把 `scripts/verify_spektrafilm.py` 与
`scripts/license_check.py` 跑到真结论。

| 文件 | 上游路径 | 用途 |
|---|---|---|
| `profiles/*.json`（28 个） | `src/spektrafilm/data/profiles/` | 逐字段对账：本地 130 个 profile 是否覆盖且未改数值 |
| `SPEKTRAFILM_LICENSE.txt` | 仓库根 | 逐字节比对：包内那份必须与上游原文一致 |

- 内容与上游 **`6ec371b`（2026-05-31，见 `refs/spektrafilm-baseline.json`）逐字节相同**，
  只是拷了一份，没有改动；许可原文的 CC BY-SA 4.0 与署名要求见文件本身。
- 完整仓库（含 331 个提交的历史、`img/`、桌面 GUI）不进 git——那是 `scripts/fetch_upstream.sh`
  的事，只有 `scripts/spektrafilm_audit.py`（要读提交历史）需要它。
- 上游更新后：跑 `scripts/fetch_upstream.sh` 拉完整仓库，比对通过再重新拷这一份。
