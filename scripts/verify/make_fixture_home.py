#!/usr/bin/env python3
"""検証用のホームを作る。使い方: make_fixture_home.py <作る場所>

<作る場所>/home をホームとして、<作る場所>/outside をホームの外（外付けSSDのつもり）として作る。
何度実行しても同じ中身になる（作り直す）。dev版は`FILY_HOME=<作る場所>/home`で起動する。
"""
import os, shutil, struct, sys, time, unicodedata, zlib

base = os.path.abspath(sys.argv[1])
home, outside = os.path.join(base, "home"), os.path.join(base, "outside")
for d in (home, outside):
    shutil.rmtree(d, ignore_errors=True)


def png(w, h, rgb):
    raw = b"".join(b"\x00" + bytes(rgb) * w for _ in range(h))
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")


def write(root, rel, data=None, age=0):
    """age: 変更日時を何秒前にするか"""
    path = os.path.join(root, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if data is None:
        data = ("fixture " + rel + "\n").encode()
    with open(path, "wb") as f:
        f.write(data)
    t = time.time() - age
    os.utime(path, (t, t))


DAY = 86400
# 最近の対象。old-report.pdfは変更日時が90日前だが、いま置いたので「最近」の上のほうに出る
write(home, "Downloads/old-report.pdf", age=90 * DAY)
write(home, "Downloads/photo.png", png(320, 200, (200, 80, 120)), age=600)
write(home, "Downloads/archive.zip", age=3 * 3600)
write(home, "Downloads/.hidden-download", age=10)
write(home, "Downloads/" + unicodedata.normalize("NFD", "ガイドブック.txt"), age=2 * DAY)
write(home, "Desktop/memo.md", age=3600)
write(home, "Desktop/shot.png", png(320, 200, (60, 120, 220)), age=5 * DAY)
write(home, "Library/Caches/capit/2026-12-15_14-02-11.png", png(320, 200, (120, 200, 90)), age=60)
write(home, "Library/Caches/capit/2026-12-15_13-58-40.png", png(320, 200, (230, 160, 40)), age=240)
# インデックスから外れるもの
write(home, "Library/Preferences/secret.plist")
write(home, "OrbStack/machine/inside.txt")
write(home, ".config/tool/config.toml")
write(home, ".Trash/trashed.txt")
# Dropbox（実体は~/Libraryの下。ホームの直下からリンクする）
write(home, "Library/CloudStorage/Dropbox/Brewfile.txt", age=7 * DAY)
write(home, "Library/CloudStorage/Dropbox/docs/plan.md", age=8 * DAY)
write(home, "Library/CloudStorage/Dropbox/dotfiles/.claude/CLAUDE.md", age=9 * DAY)
write(home, "Library/CloudStorage/Dropbox/dotfiles/.claude/skills/weekly_notes/SKILL.md", age=9 * DAY)
write(home, "Library/CloudStorage/Dropbox/dotfiles/.zshrc", age=9 * DAY)
os.symlink("Library/CloudStorage/Dropbox", os.path.join(home, "Dropbox"))
# 実際のホームと同じく、~/.claudeの中のskillsはDropboxの中へのリンク。ホームの直下の隠しフォルダは、インデックスから外れる
write(home, ".claude/projects/session.jsonl")
os.symlink("../Dropbox/dotfiles/.claude/skills", os.path.join(home, ".claude", "skills"))
# iCloud Drive（実体は~/Libraryの下。リンクはない）。iCloud Driveの外のアプリの場所は、インデックスから外れる
write(home, "Library/Mobile Documents/com~apple~CloudDocs/receipt.pdf", age=4 * DAY)
write(home, "Library/Mobile Documents/com~apple~CloudDocs/Documents/tax/2026-receipt.pdf", age=6 * DAY)
write(home, "Library/Mobile Documents/com~apple~CloudDocs/.Trash/trashed-in-icloud.txt")
write(home, "Library/Mobile Documents/iCloud~md~obsidian/Documents/note.md")
# プロジェクト（生成物・パッケージ・深い場所のリンク）
write(home, "proj/README.md", age=10 * DAY)
write(home, "proj/src/index.ts", age=10 * DAY)
write(home, "proj/node_modules/pkg/index.js")
write(home, "proj/.git/config")
write(home, "proj/build/out.o")
write(home, "proj/.DS_Store")
write(home, "proj/.claude/launch.json", age=10 * DAY)
write(home, "proj/.claude/worktrees/copy/README.md")
write(home, "proj/dist/bundle.js")
write(home, "proj/Sample.app/Contents/Info.plist")
write(home, "notes/README.md", age=20 * DAY)
write(home, "notes/ideas/pricing.md", age=21 * DAY)
os.makedirs(os.path.join(home, "empty"))
# ホームの外（リンク先）
write(outside, "station/CHANGELOG.md", age=DAY)
write(outside, "station/docs/operations.md", age=2 * DAY)
write(outside, "station/docs/station/mini.md", age=3 * DAY)
write(outside, "station/docs/workbench/ui.md", age=4 * DAY)
write(outside, "station/node_modules/x/y.js")
write(outside, "deep/deep-file.txt")
os.symlink(os.path.join(outside, "station"), os.path.join(home, "station"))
os.symlink(os.path.join(outside, "deep"), os.path.join(home, "notes", "deep-link"))
os.symlink("/nonexistent/fily-broken", os.path.join(home, "broken"))
# 実際のホームと同じく、Libraryは隠しフォルダにする
os.chflags(os.path.join(home, "Library"), os.stat(os.path.join(home, "Library")).st_flags | 0x8000)  # UF_HIDDEN
print(home)
