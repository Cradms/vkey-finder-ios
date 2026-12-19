#!/usr/bin/env python3
"""离线解析 VKeyFinder-keyfiles.json（base64 文件包）。

用法:
  python parse_vkey_dump.py VKeyFinder-keyfiles.json [out_dir]

输出:
  out_dir/files/...                原始文件
  out_dir/plist_dump.txt           plist 递归展开
  out_dir/sqlite_dump.txt          SQLite 表结构 + 前若干行
  out_dir/key_hits.txt             关键字段/关键字命中
  out_dir/summary.txt              摘要
"""
import sys, os, json, base64, plistlib, sqlite3, re, hashlib, io
from pathlib import Path

KEY_TERMS = [
    "wrapkey", "wrap_key", "privkey", "privatekey", "private_key", "kcom",
    "discval", "disc_val", "keycomderivedata", "krindex", "rkindex", "rootkeyindex",
    "cywallid", "cywall_id", "personid", "useridhashdata", "serialnumber", "sn",
    "cert", "vkeyinfo", "gdvkeyinfo", "certspin", "usedcounts", "serviceuuid",
    "writeuuid", "indicateuuid", "carid", "userid", "token", "vkey_store",
    "cywall_store", "dk_vkey", "store.db", "chanvk1", "cywall",
]
STRONG = {"wrapkey", "wrap_key", "privkey", "kcom", "discval", "disc_val",
          "keycomderivedata", "krindex", "rkindex", "cywallid", "personid",
          "useridhashdata", "vkeyinfo", "gdvkeyinfo", "chanvk1"}

def is_hexish(s, minlen=8):
    t = re.sub(r"[\s:\-]", "", s or "").strip()
    return len(t) >= minlen and len(t) % 2 == 0 and re.fullmatch(r"[0-9a-fA-F]+", t or "") is not None

def printable(bs, n=240):
    if isinstance(bs, str):
        s = bs
    else:
        s = bytes(bs).decode("utf-8", "replace")
    s = "".join(ch if 32 <= ord(ch) < 127 or ch in "\n\t" else "·" for ch in s)
    s = re.sub(r"[·]{3,}", "···", s)
    return s[:n]

def walk_plist(obj, path, out, hits, depth=0):
    if depth > 30:
        return
    if isinstance(obj, dict):
        for k, v in obj.items():
            ks = str(k)
            p = f"{path}.{ks}" if path else ks
            low = ks.lower()
            if any(t in low for t in KEY_TERMS) or any(t in str(v).lower() for t in STRONG):
                hits.append(("plist", p, printable(v, 500)))
            walk_plist(v, p, out, hits, depth + 1)
    elif isinstance(obj, list):
        for i, v in enumerate(obj[:2000]):
            walk_plist(v, f"{path}[{i}]", out, hits, depth + 1)
    else:
        if isinstance(obj, bytes):
            text = printable(obj, 400)
            hexlen = len(obj)
            desc = f"<data {hexlen} B> {text} | hex={obj[:64].hex()}"
        else:
            desc = repr(obj)
            text = str(obj)
        out.append(f"{path} = {desc}")
        low = (path + " " + text).lower()
        for t in STRONG:
            if t in low:
                hits.append(("plist", path, desc[:800]))
                break

def analyze_sqlite(path, out, hits):
    try:
        con = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
        cur = con.cursor()
        tabs = [r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()]
        out.append(f"=== {path.name} SQLite tables: {tabs}")
        for t in tabs:
            try:
                cols = cur.execute(f'PRAGMA table_info("{t}")').fetchall()
                out.append(f"TABLE {t}: {[(c[1], c[2]) for c in cols]}")
                rows = cur.execute(f'SELECT * FROM "{t}" LIMIT 50').fetchall()
                for row in rows:
                    desc = []
                    for i, v in enumerate(row):
                        if isinstance(v, (bytes, bytearray, memoryview)):
                            b = bytes(v)
                            desc.append(f"<blob {len(b)} B> {printable(b,300)} hex={b[:64].hex()}")
                            low = (printable(b, 2000) + " " + " ".join(KEY_TERMS)).lower()
                            if any(term in printable(b, 2000).lower() for term in STRONG):
                                hits.append(("sqlite", f"{t} row blob", desc[-1]))
                        elif isinstance(v, str):
                            desc.append(repr(v)[:500])
                            if any(term in v.lower() for term in STRONG):
                                hits.append(("sqlite", t, desc[-1][:800]))
                        else:
                            desc.append(repr(v))
                    out.append("  ROW " + " | ".join(desc))
            except Exception as e:
                out.append(f"TABLE {t} error: {e}")
        con.close()
    except Exception as e:
        out.append(f"sqlite error {e}")

def analyze_raw(path, data, out, hits):
    low = data.lower()
    for term in KEY_TERMS:
        idx = low.find(term.encode())
        if idx >= 0:
            lo = max(0, idx - 80); hi = min(len(data), idx + len(term) + 160)
            sn = printable(data[lo:hi], 400)
            out.append(f"{path.name}: {term} @ {idx}: {sn}")
            if term in STRONG:
                hits.append(("raw", f"{path.name}@{idx}", sn))

def main():
    if len(sys.argv) < 2:
        print(__doc__); sys.exit(2)
    src = Path(sys.argv[1]); outdir = Path(sys.argv[2] if len(sys.argv) > 2 else (src.parent / (src.stem + "-parsed")))
    filesdir = outdir / "files"; filesdir.mkdir(parents=True, exist_ok=True)
    data = json.loads(src.read_text(encoding="utf-8"))
    pl = []; sq = []; raw = []; hits = []; summary = []
    summary.append(f"tool={data.get('tool')} generatedAt={data.get('generatedAt')} containers={len(data.get('containers', []))} files={len(data.get('files', []))}")
    for i, f in enumerate(data.get("files", [])):
        rel = f.get("relativePath") or f"file_{i}"
        safe = re.sub(r"[^A-Za-z0-9._/\-]+", "_", rel).strip("/").replace("..", "_")
        dst = filesdir / safe
        dst.parent.mkdir(parents=True, exist_ok=True)
        try:
            rawb = base64.b64decode(f.get("base64", ""), validate=False)
        except Exception as e:
            summary.append(f"BAD base64 {rel}: {e}"); continue
        dst.write_bytes(rawb)
        summary.append(f"FILE {i}: {rel} | {len(rawb)} B | sha256={hashlib.sha256(rawb).hexdigest()} | container={f.get('source')} {f.get('container')}")
        name = rel.lower()
        if name.endswith(".plist") or rawb.startswith(b"bplist00"):
            try:
                obj = plistlib.loads(rawb)
                pl.append(f"\n===== {rel} ({len(rawb)} B) =====")
                walk_plist(obj, "", pl, hits)
            except Exception as e:
                pl.append(f"\n===== {rel} plist parse error: {e} =====")
        if rawb.startswith(b"SQLite format 3"):
            sq.append(f"\n===== {rel} =====")
            analyze_sqlite(dst, sq, hits)
        if name.endswith((".plist", ".db", ".sqlite", ".json", ".xml", ".dat", ".bin", ".key", ".txt")) or b"vkey" in rawb.lower() or b"wrapkey" in rawb.lower():
            analyze_raw(dst, rawb, raw, hits)
    outdir.joinpath("summary.txt").write_text("\n".join(summary), encoding="utf-8")
    outdir.joinpath("plist_dump.txt").write_text("\n".join(pl), encoding="utf-8")
    outdir.joinpath("sqlite_dump.txt").write_text("\n".join(sq), encoding="utf-8")
    outdir.joinpath("key_hits.txt").write_text("\n".join(f"[{k}] {p} = {v}" for k, p, v in hits), encoding="utf-8")
    print("\n".join(summary))
    print(f"\nplist lines={len(pl)} sqlite lines={len(sq)} key_hits={len(hits)}")
    print("outdir=", outdir)

if __name__ == "__main__":
    main()
