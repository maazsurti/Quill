import json, re, subprocess, sys, time
from pathlib import Path

DEV = "macos-app-app.quill.Quill.e2e.finalverify"
BUNDLE = "app.quill.Quill.e2e.finalverify"
APP = "/private/tmp/Quill-e2e-dd-841cbcf0/E2E/finalverify/Quill.app"
FIX = "/private/tmp/quill-e2e-fixtures-finalverify/finalverify"
SHOTS = Path("/private/tmp/quill-finalverify-shots")
SHOTS.mkdir(parents=True, exist_ok=True)
FRAME_RE = re.compile(r"\((-?[\d.]+),(-?[\d.]+),([\d.]+),([\d.]+)\)")

def argent(*args, timeout=120):
    cmd = ["argent", "run", *args]
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    out = p.stdout or ""
    try:
        i, j = out.index("{"), out.rindex("}") + 1
        return json.loads(out[i:j]), p.returncode, out
    except Exception:
        return None, p.returncode, out + (p.stderr or "")

def desc():
    d, rc, raw = argent("describe", "--udid", DEV)
    if d is None:
        raise RuntimeError(f"describe failed rc={rc}: {raw[:400]}")
    return d.get("description", "")

def parse(text):
    rows = []
    for line in text.splitlines():
        m = FRAME_RE.search(line)
        if not m:
            continue
        x, y, w, h = (float(v) for v in m.groups())
        mid = re.search(r'id="([^"]*)"', line)
        rows.append({"line": line.strip(), "x": x, "y": y, "w": w, "h": h,
                     "id": mid.group(1) if mid else "", "raw": line})
    return rows

def find(rows, id_contains=None, text_contains=None):
    out = []
    for r in rows:
        if id_contains is not None and id_contains not in r["id"]:
            continue
        if text_contains is not None and text_contains not in r["line"]:
            continue
        out.append(r)
    return out

def shot(name, scale="1.0"):
    path = SHOTS / f"{name}.png"
    d, rc, raw = argent("screenshot", "--udid", DEV, "--scale", scale,
                        "--includeImageInContext", "false", "--out", str(path), timeout=120)
    if rc != 0 or not path.exists():
        raise RuntimeError(f"screenshot {name} failed: {raw[:300]}")
    return path

def wait_desc(pred, timeout=25, label=""):
    t0 = time.time()
    last = ""
    while time.time() - t0 < timeout:
        last = desc()
        if pred(last, parse(last)):
            return last, time.time() - t0
        time.sleep(0.4)
    raise RuntimeError(f"timeout waiting {label}; last desc tail: {last[-600:]}")

def tap_el(el):
    cx, cy = el["x"] + el["w"] / 2, el["y"] + el["h"] / 2
    d, rc, raw = argent("gesture-tap", "--udid", DEV, "--x", f"{cx:.4f}", "--y", f"{cy:.4f}")
    if rc != 0:
        raise RuntimeError(f"tap failed {raw[:300]}")
    return cx, cy

def tap_pdf(label, timeout=15):
    text, _ = wait_desc(lambda t, r: any((chr(34) + label + chr(34)) in e["line"] and e["w"] > 0 for e in r), timeout, "label " + label)
    cands = [e for e in parse(text) if (chr(34) + label + chr(34)) in e["line"] and e["w"] > 0]
    btns = [e for e in cands if "AXButton" in e["line"]]
    el = (btns or cands)[0]
    print(f"tap_pdf {label}: {el['line'][:180]}")
    return tap_el(el), el

def tap_id(idstr, timeout=15):
    text, _ = wait_desc(lambda t, r: any(e["w"] > 0 for e in find(r, id_contains=idstr)), timeout, f"id {idstr}")
    el = [e for e in find(parse(text), id_contains=idstr) if e["w"] > 0][0]
    return tap_el(el), el

def menu(*path):
    args = ["menu-bar", "--udid", DEV, "--action", "choose"]
    for p in path:
        args += ["--path", p]
    d, rc, raw = argent(*args)
    if rc != 0:
        raise RuntimeError(f"menu {path} failed: {raw[:400]}")
    return d

def keyboard(text=None, key=None, delay_ms=None):
    args = ["keyboard", "--udid", DEV]
    if text is not None:
        args += ["--text", text]
    if key is not None:
        args += ["--key", key]
    if delay_ms:
        args += ["--delayMs", str(delay_ms)]
    d, rc, raw = argent(*args)
    if rc != 0:
        raise RuntimeError(f"keyboard failed: {raw[:300]}")
    return d

def paste(text):
    d, rc, raw = argent("paste", "--udid", DEV, "--text", text)
    if rc != 0:
        raise RuntimeError(f"paste failed: {raw[:300]}")
    return d

def open_url(url):
    d, rc, raw = argent("open-url", "--udid", DEV, "--url", url)
    if rc != 0:
        raise RuntimeError(f"open-url failed: {raw[:400]}")

def open_project(path, scheme=None, timeout=30):
    try:
        pre = desc()
    except Exception:
        pre = ""
    open_url("file://" + path)
    wait_desc(lambda t, r: "FileTree" in t or "Sidebar" in t, 20, "FileTree")
    if scheme and scheme not in pre:
        wait_desc(lambda t, r: scheme in t, timeout, f"scheme {scheme}")

def finder_rows(rows):
    seen = {}
    for r in rows:
        if r["id"].startswith("finder.row."):
            seen.setdefault(r["id"], []).append(r)
    return seen

def panel_measure(rows, W, H, chrome_size=13.0):
    scale = chrome_size / 13.0
    pad = round(8 * scale)
    def first(pred):
        xs = [r for r in rows if pred(r)]
        return xs[0] if xs else None
    icon = first(lambda r: '"Search"' in r["line"] and r["w"] > 0)
    fld = first(lambda r: "Find a file by name" in r["line"] and "AXTextField" in r["line"])
    scope = first(lambda r: '"Scope"' in r["line"] and "PopUp" in r["line"])
    scroll = first(lambda r: "AXScrollArea" in r["line"] and r["y"] > 0.09 and r["w"] > 0.2)
    out = {}
    if icon and scope:
        left = icon["x"] * W - pad
        right = (scope["x"] + scope["w"]) * W + pad
        out["panelW_fieldscope"] = round(right - left, 1)
        out["panelLeft"] = round(left, 1)
        out["panelRight"] = round(right, 1)
        out["panelH"] = round(scope["h"] * H + 2 * pad, 1)
        out["center"] = round((left + right) / 2, 1)
    if scroll:
        out["scrollW"] = round(scroll["w"] * W, 1)
        out["panelW_scrollPlus16"] = round(scroll["w"] * W + 16 * scale, 1)
        out["scrollYpt"] = round(scroll["y"] * H, 1)
        out["scrollHpt"] = round(scroll["h"] * H, 1)
    if fld:
        out["fieldFrac"] = (round(fld["x"], 3), round(fld["w"], 3))
    return out

def editor_left(rows, W):
    sp = [r for r in rows if "AXSplitter" in r["line"] and r["x"] < 0.5]
    if sp:
        m = re.search(r'value="([\d.]+)"', sp[0]["line"])
        if m:
            return float(m.group(1))
    ft = find(rows, id_contains="FileTree")
    if ft:
        return ft[0]["w"] * W
    return 0.0

def print_rows(rows, H, W):
    groups = finder_rows(rows)
    items = []
    for rid, els in groups.items():
        els = sorted(els, key=lambda e: e["y"])
        name_el = els[0]
        items.append((name_el["y"] * H, rid, name_el["x"] * W, name_el["w"] * W))
    items.sort()
    prev = None
    for y, rid, xpt, wpt in items:
        pitch = "" if prev is None else f" pitch={y - prev:.1f}pt"
        print(f"  row y={y:.1f}pt x={xpt:.1f} w={wpt:.1f}{pitch} {rid}")
        prev = y
    return items

def clear_finder_query():
    keyboard(key="command+a")
    time.sleep(0.2)
    keyboard(key="backspace")
    time.sleep(0.4)

def open_finder(wait_s=8):
    t0 = time.time()
    last_err = None
    while time.time() - t0 < 30:
        try:
            if "Find a file by name" in desc():
                return
        except Exception:
            pass
        try:
            menu("File", "Open Quickly…")
            wait_desc(lambda t, r: "Find a file by name" in t, 3, "finder field")
            return
        except Exception as e:
            last_err = e
            time.sleep(0.8)
    raise RuntimeError(f"open_finder failed after retries: {last_err}")

def img_size(path):
    from PIL import Image
    return Image.open(path).size

def cmd_finder1():
    open_project(f"{FIX}/main", scheme="FinalVerify")
    time.sleep(1.0)
    open_finder()
    time.sleep(0.6)
    p = shot("F1-collapsed")
    W, H = img_size(p)
    text = desc()
    (SHOTS / "F1-collapsed-ax.txt").write_text(text)
    rows = parse(text)
    m = panel_measure(rows, W, H)
    el = editor_left(rows, W)
    print(f"F1 png={W}x{H} editorLeftPt={el:.1f} editorCenter={(el + W) / 2:.1f}")
    print(f"F1 panel={m}")
    if "center" in m:
        print(f"F1 clearanceL={m['panelLeft'] - el:.1f}pt clearanceR={W - m['panelRight']:.1f}pt centerOffset={m['center'] - (el + W) / 2:.1f}pt")
    paste("AddAddress")
    wait_desc(lambda t, r: "finder.row.Sources/AddAddressVC.swift" in t, 10, "AddAddress rows")
    time.sleep(0.5)
    shot("F3-expanded-few")
    text = desc()
    (SHOTS / "F3-expanded-few-ax.txt").write_text(text)
    rows = parse(text)
    print(f"F3 png={W}x{H} panel={panel_measure(rows, W, H)}")
    print("F3 rows:"); print_rows(rows, H, W)
    keyboard(key="arrow-down"); time.sleep(0.4)
    shot("F8-arrow-down")
    text = desc(); (SHOTS / "F8-arrow-down-ax.txt").write_text(text)
    print("F8 after arrow-down:"); print_rows(parse(text), H, W)
    keyboard(key="arrow-up"); time.sleep(0.4)
    shot("F8-arrow-up")
    text = desc(); (SHOTS / "F8-arrow-up-ax.txt").write_text(text)
    print("F8 after arrow-up:"); print_rows(parse(text), H, W)
    clear_finder_query()
    paste("AVeryLongFileName")
    wait_desc(lambda t, r: "AVeryLongFileNameThatExistsOnly" in t, 10, "long row")
    time.sleep(0.4)
    shot("F9-long-name")
    text = desc(); (SHOTS / "F9-long-name-ax.txt").write_text(text)
    print(f"F9 panel={panel_measure(parse(text), W, H)}")
    print("F9 rows:"); print_rows(parse(text), H, W)
    clear_finder_query()
    time.sleep(0.8)
    shot("F10-cleared-collapsed")
    text = desc(); (SHOTS / "F10-cleared-ax.txt").write_text(text)
    print(f"F10-after-clear panel={panel_measure(parse(text), W, H)}")
    paste("zzqxj")
    wait_desc(lambda t, r: "No Matching Files" in t, 10, "no matching")
    time.sleep(0.4)
    shot("F5-nomatch-gibberish")
    text = desc(); (SHOTS / "F5-nomatch-ax.txt").write_text(text)
    print(f"F5 panel={panel_measure(parse(text), W, H)}")
    clear_finder_query()
    paste("🔍🔍zz")
    wait_desc(lambda t, r: "No Matching Files" in t, 10, "emoji no matching")
    time.sleep(0.3)
    shot("F5b-nomatch-emoji")
    text = desc(); (SHOTS / "F5b-emoji-ax.txt").write_text(text)
    print(f"F5b panel={panel_measure(parse(text), W, H)}")
    clear_finder_query()
    paste("ManyFile")
    wait_desc(lambda t, r: "finder.row.Sources/Many/ManyFile" in t, 10, "many rows")
    time.sleep(0.5)
    shot("F4-many-top")
    text = desc(); (SHOTS / "F4-many-top-ax.txt").write_text(text)
    rows = parse(text)
    print(f"F4 top panel={panel_measure(rows, W, H)}")
    print("F4 top rows:"); print_rows(rows, H, W)
    scroll = [r for r in rows if "AXScrollArea" in r["line"] and r["w"] > 0.2]
    cx = scroll[0]["x"] + scroll[0]["w"] / 2 if scroll else 0.57
    cy = scroll[0]["y"] + scroll[0]["h"] / 2 if scroll else 0.3
    prev_ids = None
    for i in range(6):
        d, rc, raw = argent("gesture-scroll", "--udid", DEV, "--x", f"{cx:.3f}", "--y", f"{cy:.3f}", "--deltaY", "0.95")
        time.sleep(0.5)
        text = desc(); rows = parse(text)
        ids = sorted(finder_rows(rows).keys())
        print(f"F4 scroll{i} rc={rc} first={ids[0] if ids else None} last={ids[-1] if ids else None} n={len(ids)}")
        if ids == prev_ids:
            break
        prev_ids = ids
    shot("F4-many-bottom")
    text = desc(); (SHOTS / "F4-many-bottom-ax.txt").write_text(text)
    rows = parse(text)
    items = print_rows(rows, H, W)
    m = panel_measure(rows, W, H)
    print(f"F4 bottom panel={m}")
    if items and m.get("scrollYpt") is not None:
        last_bottom = items[-1][0] + 30
        panel_bottom = m["scrollYpt"] + m["scrollHpt"]
        print(f"F4 lastRowTopPt={items[-1][0]:.1f} approxTextBottom={last_bottom:.1f} scrollBottom={panel_bottom:.1f} gapBelowText={panel_bottom - last_bottom:.1f}pt")
    keyboard(key="escape"); time.sleep(0.4)
    open_finder()
    time.sleep(0.4)
    shot("F6-scope-before")
    text = desc(); rows = parse(text)
    scope = [r for r in rows if '"Scope"' in r["line"] and "PopUp" in r["line"]]
    print(f"F6 scope el={scope[0]['line'] if scope else None}")
    paste("Add")
    wait_desc(lambda t, r: "AddAddressVC" in t, 10, "Add rows pre-scope")
    text = desc(); rows = parse(text)
    scope = [r for r in rows if '"Scope"' in r["line"] and "PopUp" in r["line"]]
    if scope:
        tap_el(scope[0]); time.sleep(0.8)
    shot("F6-scope-menu")
    text = desc(); (SHOTS / "F6-scope-menu-ax.txt").write_text(text)
    print("F6 menu-desc lines with scope titles:")
    for line in text.splitlines():
        if any(k in line for k in ("Workspace", "Current File", "Open Tabs", "Scope")):
            print("  ", line.strip()[:220])
    tapped = None
    rows = parse(text)
    for cand in rows:
        if "Open Tabs" in cand["line"] and cand["w"] > 0:
            tapped = cand; break
    if tapped:
        tap_el(tapped); time.sleep(0.8)
        shot("F6-scope-opentabs")
        text = desc(); (SHOTS / "F6-scope-opentabs-ax.txt").write_text(text)
        print("F6 after Open Tabs tap:")
        for line in text.splitlines():
            if any(k in line for k in ("No Open Files", "No Matching", "Open a file", "finder.row")):
                print("  ", line.strip()[:220])
    else:
        print("F6 BLOCKED-CANDIDATE: no tappable Open Tabs item in AX; menu shot+desc saved")
    keyboard(key="escape")

def ensure_workspace_scope():
    text = desc(); rows = parse(text)
    scope = [r for r in rows if '"Scope"' in r["line"] and "PopUp" in r["line"]]
    if not scope:
        print('ensure-scope: picker not found'); return
    if 'value="Workspace"' in scope[0]["line"]:
        print('ensure-scope: already Workspace'); return
    print(f"ensure-scope: switching from {scope[0]['line'][:120]}")
    tap_el(scope[0]); time.sleep(0.7)
    text = desc()
    for cand in parse(text):
        if '"Workspace"' in cand["line"] and cand["w"] > 0 and "MenuItem" in cand["line"]:
            tap_el(cand); time.sleep(0.7); print('ensure-scope: tapped Workspace menu item'); return
    print('ensure-scope: Workspace menu item not found')

def cmd_f2():
    open_finder(); time.sleep(0.5)
    ensure_workspace_scope()
    clear_finder_query(); time.sleep(0.3)
    keyboard(text="A", delay_ms=700); time.sleep(0.15)
    p = shot("F2-after-A"); W, H = img_size(p)
    text = desc(); (SHOTS / "F2-after-A-ax.txt").write_text(text)
    print("F2 after A:"); a = print_rows(parse(text), H, W)
    keyboard(text="d", delay_ms=700); time.sleep(0.15)
    shot("F2-after-Ad-2ndchar")
    text = desc(); (SHOTS / "F2-after-Ad-ax.txt").write_text(text)
    print("F2 after Ad (2nd char):"); b = print_rows(parse(text), H, W)
    keyboard(text="d", delay_ms=700); time.sleep(0.4)
    shot("F2-after-Add")
    text = desc(); (SHOTS / "F2-after-Add-ax.txt").write_text(text)
    print("F2 after Add:"); c = print_rows(parse(text), H, W)
    def top(items):
        return round(items[0][0], 1) if items else None
    print(f"F2 topRowY A={top(a)} Ad={top(b)} Add={top(c)}")
    keyboard(key="escape")

def pdf_state(label):
    text = desc(); rows = parse(text)
    q = chr(34)
    def by_label(lab):
        xs = [r for r in rows if (q + lab + q) in r["line"]]
        return xs[0]["line"].strip()[:230] if xs else "MISSING"
    def by_value(pat):
        xs = [r for r in rows if pat in r["line"]]
        return xs[0]["line"].strip()[:230] if xs else "MISSING"
    print(f"{label} pageField(Current page): {by_label('Current page')}")
    print(f"{label} pageCount: {by_value('of 4') if 'of 4' in text else by_value('of ')}")
    print(f"{label} zoom: {by_value('%')}")
    print(f"{label} prev: {by_label('Previous Page')}")
    print(f"{label} next: {by_label('Next Page')}")
    return text, rows

def page_bounds(path):
    from PIL import Image
    im = Image.open(path).convert("RGB")
    W, H = im.size
    best = (0, 0, 0)
    for y in range(80, H - 40, 6):
        run_start = None
        for x in range(0, W, 4):
            r, g, b = im.getpixel((x, y))
            if r > 235 and g > 235 and b > 235:
                if run_start is None: run_start = x
                run = x - run_start
                if run > best[2]:
                    best = (run_start, y, run)
            else:
                run_start = None
    print(f"page-white-run approx left={best[0]} y={best[1]} width={best[2]} (png {W}x{H})")
    return best

def cmd_pdf1():
    keyboard(key="escape"); time.sleep(0.4)
    open_finder()
    ensure_workspace_scope()
    clear_finder_query()
    paste("Report")
    wait_desc(lambda t, r: "finder.row.Report.pdf" in t, 10, "report row")
    keyboard(key="enter")
    wait_desc(lambda t, r: "pdfViewer.toolbar" in t or "of 4" in t, 15, "pdf toolbar")
    time.sleep(0.8)
    p = shot("P1-open-fit"); pdf_state("P1"); page_bounds(p)
    tap_pdf("Next Page"); time.sleep(0.6)
    shot("P2-page2"); pdf_state("P2-page2")
    tap_pdf("Previous Page"); time.sleep(0.6)
    shot("P2-back-page1"); pdf_state("P2-back")
    tap_pdf("Single Page") if "Single Page" in desc() else tap_pdf("Continuous Scrolling"); time.sleep(0.8)
    shot("P3-continuous"); pdf_state("P3-cont")
    tap_pdf("Single Page") if "Single Page" in desc() else tap_pdf("Continuous Scrolling"); time.sleep(0.8)
    shot("P3-single-again"); pdf_state("P3-single")
    tap_pdf("Zoom In"); time.sleep(0.5); shot("P4-zoom-in"); pdf_state("P4-zoomin")
    tap_pdf("Zoom Out"); time.sleep(0.5); shot("P4-zoom-out"); pdf_state("P4-zoomout")
    tap_pdf("Fit"); time.sleep(0.5); shot("P4-fit"); pdf_state("P4-fit")
    tap_pdf("Actual Size"); time.sleep(0.5); shot("P4-actual-size"); pdf_state("P4-actual")
    tap_pdf("Rotate"); time.sleep(0.6); p = shot("P5-rotated"); page_bounds(p)
    for _ in range(3):
        tap_pdf("Rotate"); time.sleep(0.3)
    tap_pdf("Fit"); time.sleep(0.5)
    tap_pdf("Thumbnails"); time.sleep(0.8)
    shot("P6-thumbnails-on"); pdf_state("P6")
    text = desc(); rows = parse(text)
    thumbs = [r for r in rows if "pdfViewer.thumbnails" in r["id"] and r["w"] > 0.05]
    print(f"P6 thumbs els={[(round(t['x'],3), round(t['y'],3), round(t['w'],3), round(t['h'],3)) for t in thumbs]}")
    tapped = False
    def page_now():
        t = desc()
        m = re.search(r'"Current page" value="(\d)"', t)
        if not m:
            m = re.search(r'value="(\d)"[^\n]*Current page', t)
        return m.group(1) if m else None
    print(f"P6 page before thumb taps={page_now()}")
    cx = (thumbs[0]["x"] + thumbs[0]["w"] / 2) if thumbs else 0.183
    for fy in (0.30, 0.42, 0.54, 0.66, 0.78):
        d, rc, raw = argent("gesture-tap", "--udid", DEV, "--x", f"{cx:.4f}", "--y", f"{fy:.4f}")
        time.sleep(0.6)
        pg = page_now()
        print(f"P6 tap x={cx:.3f} y={fy} rc={rc} pageNow={pg}")
        if pg == "3":
            tapped = True; break
    print(f"P6 thumbnail-tap-to-page3={tapped}")
    shot("P6-after-thumb-tap"); pdf_state("P6-final")
    tap_pdf("Find"); time.sleep(0.5)
    time.sleep(0.4)
    keyboard(text="Seahorse", delay_ms=120); time.sleep(0.8)
    shot("P7-find-seahorse"); pdf_state("P7")
    text = desc()
    for line in text.splitlines():
        if "pdfViewer.findCount" in line or "of 1" in line or "No results" in line:
            print("P7 line:", line.strip()[:220])
    keyboard(key="command+a"); paste("zzqqx"); time.sleep(0.8)
    shot("P8-find-noresults"); pdf_state("P8")
    text = desc()
    for line in text.splitlines():
        if "findCount" in line or "No results" in line:
            print("P8 line:", line.strip()[:220])
    try:
        tap_pdf("Close Find")
    except Exception as e:
        print("P8 findClose tap failed", e)
    time.sleep(0.4)
    menu("File", "Open Quickly…"); time.sleep(0.8)
    shot("F12-finder-over-pdf")
    text = desc(); (SHOTS / "F12-finder-over-pdf-ax.txt").write_text(text)
    print(f"F12 finder-present={'Find a file by name' in text} pdf-present={'pdfViewer.toolbar' in text or 'of 4' in text}")
    keyboard(key="escape"); time.sleep(0.4)
    open_finder(); paste("Corrupt")
    wait_desc(lambda t, r: "finder.row.Corrupt.pdf" in t, 10, "corrupt row")
    keyboard(key="enter")
    wait_desc(lambda t, r: "Can't Open PDF" in t, 12, "corrupt state")
    time.sleep(0.5)
    shot("P9-corrupt")

def cmd_diff():
    open_project(f"{FIX}/main", scheme="FinalVerify")
    time.sleep(0.8)
    text, _ = wait_desc(lambda t, r: True, 5, "desc")
    rows = parse(text)
    tabs = [r for r in rows if "Changes" in r["line"] and "navigator" in r["id"]]
    if tabs: tap_el(tabs[0])
    else:
        tap_pdf("Changes")
    time.sleep(1.5)
    text = desc(); rows = parse(text)
    print("diff rows:")
    for r in rows:
        if "git.change" in r["id"] or "A.swift" in r["line"]:
            print("  ", r["line"].strip()[:220])
    cand = [r for r in rows if r["id"].startswith("git.change.") and "A.swift" in r["id"] and r["w"] > 0]
    if not cand:
        cand = [r for r in rows if "A.swift" in r["line"] and r["w"] > 0]
    if cand:
        tap_el(cand[0]); time.sleep(1.5)
    shot("F13-diff")
    text = desc(); (SHOTS / "F13-diff-ax.txt").write_text(text)
    print("F13 diff lines:")
    for line in text.splitlines():
        if "git.diff" in line:
            print("  ", line.strip()[:220])
    try:
        menu("File", "Open Quickly…")
        print("F13 menu Open Quickly chosen without error")
    except Exception as e:
        print(f"F13 menu failed: {e}")
    time.sleep(1.0)
    shot("F13-finder-attempt-over-diff")
    text = desc(); (SHOTS / "F13-finder-attempt-ax.txt").write_text(text)
    print(f"F13 finder-present={'Find a file by name' in text} finder-row={'finder.row' in text} diff-still={'git.diff' in text}")
    keyboard(key="escape"); time.sleep(0.3)

def defaults(*args):
    p = subprocess.run(["defaults", *args], capture_output=True, text=True)
    return p.returncode, (p.stdout + p.stderr).strip()

def restart_app():
    d, rc, raw = argent("restart-app", "--udid", DEV, "--bundleId", BUNDLE, timeout=180)
    if rc != 0:
        raise RuntimeError(f"restart failed {raw[:400]}")
    time.sleep(1.5)

def cmd_font18():
    print("prod before:", defaults("read", "app.quill.Quill", "chromeFontSize"))
    print("e2e write 18:", defaults("write", BUNDLE, "chromeFontSize", "18"))
    restart_app()
    open_project(f"{FIX}/main", scheme="FinalVerify")
    time.sleep(1.0)
    open_finder(); time.sleep(0.6)
    p = shot("F11-18-collapsed"); W, H = img_size(p)
    text = desc(); (SHOTS / "F11-18-collapsed-ax.txt").write_text(text)
    print(f"F11-18 collapsed png={W}x{H} panel={panel_measure(parse(text), W, H, 18.0)} expectedCollapsed={round(467 * 18 / 13)}")
    paste("AddAddress")
    wait_desc(lambda t, r: "AddAddressVC" in t, 10, "18 rows")
    time.sleep(0.5)
    shot("F11-18-expanded")
    text = desc(); (SHOTS / "F11-18-expanded-ax.txt").write_text(text)
    print(f"F11-18 expanded panel={panel_measure(parse(text), W, H, 18.0)} expectedExpanded={round(640 * 18 / 13)}")
    print("F11 rows:"); print_rows(parse(text), H, W)
    keyboard(key="escape")
    print("e2e delete key:", defaults("delete", BUNDLE, "chromeFontSize"))
    restart_app()
    print("prod after restore:", defaults("read", "app.quill.Quill", "chromeFontSize"))

def cmd_gitinit():
    ident = subprocess.run(["git", "config", "--global", "--get", "user.name"], capture_output=True, text=True)
    print(f"host global git user.name rc={ident.returncode} val={ident.stdout.strip()!r}")
    ident2 = subprocess.run(["git", "config", "--global", "--get", "user.email"], capture_output=True, text=True)
    print(f"host global git user.email rc={ident2.returncode} val={ident2.stdout.strip()!r}")
    open_project(f"{FIX}/nongit")
    time.sleep(1.0)
    tap_pdf("Changes"); time.sleep(1.2)
    wait_desc(lambda t, r: "git.notRepository" in t or "Not a Git Repository" in t, 15, "notrepo")
    shot("G1-not-a-git-repo")
    text = desc(); (SHOTS / "G1-ax.txt").write_text(text)
    print("G1 lines:")
    for line in text.splitlines():
        if "notRepository" in line or "createRepository" in line or "Not a Git" in line:
            print("  ", line.strip()[:220])
    tap_id("git.createRepository")
    print("G2 tapped Create Git Repository; polling outcome...")
    outcome = "timeout"
    t0 = time.time()
    while time.time() - t0 < 30:
        text = desc()
        if "git.createRepository.error" in text or "Repository created, but" in text:
            outcome = "partial-error"; break
        if "git.notRepository" not in text and "Create Git Repository" not in text:
            outcome = "repo-live"; break
        time.sleep(0.6)
    print(f"G2 outcome={outcome} after {time.time() - t0:.1f}s")
    shot("G2-after-create")
    text = desc(); (SHOTS / "G2-ax.txt").write_text(text)
    print("G2 lines:")
    for line in text.splitlines():
        if any(k in line for k in ("createRepository", "Initial Commit", "git.changes", "Repository created")):
            print("  ", line.strip()[:240])
    has_git = Path(f"{FIX}/nongit/.git").exists()
    print(f"G2 fixture .git exists={has_git}")
    if has_git:
        lg = subprocess.run(["git", "-C", f"{FIX}/nongit", "log", "--oneline", "-3"], capture_output=True, text=True)
        print(f"G2 git log rc={lg.returncode}: {lg.stdout.strip()!r} err={lg.stderr.strip()[:200]!r}")
    tap_pdf("History"); time.sleep(1.5)
    shot("G3-history")
    text = desc(); (SHOTS / "G3-ax.txt").write_text(text)
    print("G3 lines:")
    for line in text.splitlines():
        if any(k in line for k in ("Initial Commit", "git.history", "No History")):
            print("  ", line.strip()[:240])

def ensure_my_mac():
    text = desc()
    dest = [l for l in text.splitlines() if "toolbar.destination" in l]
    print(f"ensure-mac dest line: {dest[0].strip()[:200] if dest else None}")
    if dest and "My Mac" in dest[0]:
        return
    tap_id("toolbar.destination"); time.sleep(1.2)
    text = desc()
    shot("V1-destination-menu")
    for cand in parse(text):
        if '"My Mac"' in cand["line"] and cand["w"] > 0:
            print(f"ensure-mac tapping: {cand['line'][:200]}")
            tap_el(cand); time.sleep(1.5); return
    print("ensure-mac: My Mac menu item not found in AX")

def build_and_wait(scheme, verdicts, timeout=150):
    menu("Product", "Build")
    t0 = time.time()
    last = ""
    while time.time() - t0 < timeout:
        last = desc()
        if any(v in last for v in verdicts):
            return last
        time.sleep(1.0)
    raise RuntimeError(f"build verdict timeout for {scheme}: {last[-500:]}")

def badge_colour(png_path, rows, W, H):
    from PIL import Image
    im = Image.open(png_path).convert("RGB")
    tabs = [r for r in rows if r["id"] == "navigator.tab.issues"]
    if not tabs:
        print("badge: issues tab not found"); return
    t = tabs[0]
    x0 = int((t["x"] + t["w"] - 0.014) * W); x1 = int((t["x"] + t["w"] + 0.012) * W)
    y0 = int(max(0.0, t["y"] - 0.006) * H); y1 = int((t["y"] + 0.032) * H)
    orange = red = 0; samples_o = []; samples_r = []
    for y in range(max(0, y0), min(H, y1)):
        for x in range(max(0, x0), min(W, x1)):
            r, g, b = im.getpixel((x, y))
            if r > 190 and 100 < g < 200 and b < 110 and r - b > 90:
                orange += 1
                if len(samples_o) < 5: samples_o.append((r, g, b))
            elif r > 170 and g < 100 and b < 100 and r - g > 70:
                red += 1
                if len(samples_r) < 5: samples_r.append((r, g, b))
    print(f"badge crop x[{x0},{x1}] y[{y0},{y1}] orangePx={orange} {samples_o} redPx={red} {samples_r}")
    crop = im.crop((max(0, x0 - 6), max(0, y0 - 4), min(W, x1 + 6), min(H, y1 + 4)))
    crop = crop.resize((crop.width * 6, crop.height * 6), Image.NEAREST)
    crop.save(SHOTS / "V1-badge-crop.png")
    print(f"badge crop saved V1-badge-crop.png from {png_path}")

def cmd_flicker():
    text = desc(); rows = parse(text)
    fld = [r for r in rows if "issues.filter" in r["id"] and "AXTextField" in r["line"]]
    if not fld:
        fld = [r for r in rows if "issues.filter.bar" in r["id"] and r["w"] > 0.03]
    if not fld:
        print("L1 BLOCKED: filter field not found"); return
    f = fld[0]
    print(f"L1 field frac={f['x']:.3f},{f['y']:.3f},{f['w']:.3f},{f['h']:.3f} line={f['line'][:200]}")
    (SHOTS / "L1-field-ax.txt").write_text(text)
    tap_el(f); time.sleep(0.5)
    d = SHOTS / "L1-frames"; d.mkdir(exist_ok=True)
    frames = []
    for i in range(16):
        path = d / f"frame{i:02d}.png"
        dd, rc, raw = argent("screenshot", "--udid", DEV, "--scale", "1.0", "--includeImageInContext", "false", "--out", str(path), timeout=60)
        frames.append(path)
    from PIL import Image
    import statistics
    WW, HH = Image.open(frames[0]).size
    x0 = int(f["x"] * WW); y0 = int(f["y"] * HH); fw = int(f["w"] * WW); fh = int(f["h"] * HH)
    def report(name, box):
        vals = []
        for path in frames:
            im = Image.open(path).convert("L").crop(box)
            px = list(im.getdata())
            vals.append(sum(px) / len(px))
        var = statistics.pstdev(vals) if len(vals) > 1 else 0.0
        print(f"L1 {name} box={box} meanLumRange=({min(vals):.2f}..{max(vals):.2f}) stdev={var:.3f} means={[round(v,1) for v in vals]}")
    report("glyph-left-third", (x0 + int(fw * 0.06), y0 + fh // 4, x0 + int(fw * 0.38), y0 + fh * 3 // 4))
    report("field-middle", (x0 + int(fw * 0.4), y0 + fh // 4, x0 + int(fw * 0.7), y0 + fh * 3 // 4))
    report("field-right-bg", (x0 + int(fw * 0.75), y0 + fh // 4, x0 + int(fw * 0.95), y0 + fh * 3 // 4))
    report("whole-field", (x0, y0, x0 + fw, y0 + fh))
    keyboard(text="unused", delay_ms=100); time.sleep(0.8)
    shot("L1-typed-unused")
    keyboard(key="command+a"); keyboard(key="backspace"); time.sleep(0.3)

def cmd_severity():
    open_project(f"{FIX}/FinalWarnings", scheme="FinalWarnings", timeout=40)
    time.sleep(1.0)
    ensure_my_mac()
    build_and_wait("FinalWarnings", ["Build Succeeded"])
    time.sleep(0.8)
    p = shot("V1-warnings-built")
    W, H = img_size(p)
    text = desc()
    print(f"V1 toolbar warning present={'toolbar.issue.warning' in text}")
    tap_pdf("Issues"); time.sleep(1.2)
    wait_desc(lambda t, r: "issues.row" in t and ("unusedFinal" in t or "never used" in t), 15, "warning row")
    p = shot("V1-issues-warning-row")
    text = desc(); rows = parse(text)
    (SHOTS / "V1-issues-warning-ax.txt").write_text(text)
    print("V1 row lines:")
    for line in text.splitlines():
        if "issues.row" in line:
            print("  ", line.strip()[:260])
    badge_colour(p, rows, W, H)
    cmd_flicker()
    open_project(f"{FIX}/FinalErrors", scheme="FinalErrors", timeout=40)
    time.sleep(1.0)
    ensure_my_mac()
    try:
        build_and_wait("FinalErrors", ["Build Failed"])
        print("V1 errors build verdict: Build Failed observed")
    except Exception as e:
        print(f"V1 errors build verdict NOT observed: {e}")
    time.sleep(0.8)
    p = shot("V1-errors-built")
    text = desc()
    print(f"V1 toolbar error present={'toolbar.issue.error' in text} warning={'toolbar.issue.warning' in text}")
    try:
        tap_pdf("Issues"); time.sleep(1.2)
    except Exception as e:
        print("V1 errors tap issues failed", e)
    p = shot("V1-issues-error-row")
    text = desc(); rows = parse(text)
    (SHOTS / "V1-issues-error-ax.txt").write_text(text)
    print("V1 error row lines:")
    for line in text.splitlines():
        if "issues.row" in line:
            print("  ", line.strip()[:260])

def drag_window(fromx, tox):
    d, rc, raw = argent("gesture-drag", "--udid", DEV, "--fromX", str(fromx), "--fromY", "0.5", "--toX", str(tox), "--toY", "0.5", "--durationMs", "1600")
    print(f"drag {fromx}->{tox} rc={rc} {raw[:200]}")
    time.sleep(1.2)

def sidebar_pt(text):
    rows = parse(text)
    ft = find(rows, id_contains="FileTree")
    sp = [r for r in rows if "AXSplitter" in r["line"] and r["x"] < 0.5]
    val = None
    if sp:
        m = re.search(r'value="([\d.]+)"', sp[0]["line"])
        if m: val = float(m.group(1))
    return (ft[0]["w"] if ft else None), val

def cmd_sidebar():
    open_project(f"{FIX}/main")
    time.sleep(1.0)
    p = shot("B1-wide"); W, H = img_size(p)
    text = desc(); (SHOTS / "B1-wide-ax.txt").write_text(text)
    fw, val = sidebar_pt(text)
    print(f"B1 png={W}x{H} filetreeFracW={fw} ptByFrac={(fw * W if fw else None)} splitterValuePt={val}")
    drag_window(0.999, 0.742)
    p = shot("B2-narrow"); W2, H2 = img_size(p)
    text = desc(); (SHOTS / "B2-narrow-ax.txt").write_text(text)
    fw, val = sidebar_pt(text)
    print(f"B2 png={W2}x{H2} filetreeFracW={fw} splitter={val} filetreePresent={'FileTree' in text}")
    try:
        menu("Navigate", "Show/Hide Navigator"); time.sleep(1.0)
    except Exception as e:
        print("B4 menu failed", e)
    p = shot("B4-manual-open-narrow"); W3, H3 = img_size(p)
    text = desc(); (SHOTS / "B4-ax.txt").write_text(text)
    fw, val = sidebar_pt(text)
    print(f"B4 png={W3}x{H3} filetreeFracW={fw} ptByFrac={(fw * W3 if fw else None)} splitter={val}")
    try:
        menu("Navigate", "Show/Hide Navigator"); time.sleep(1.0)
        print("B4b toggled closed again while narrow")
        shot("B4b-closed-again-narrow")
    except Exception as e:
        print("B4b toggle failed", e)
    try:
        menu("Window", "Zoom"); time.sleep(1.5)
    except Exception as e:
        print("B3 zoom failed", e)
    p = shot("B3-restored-wide"); W4, H4 = img_size(p)
    text = desc(); (SHOTS / "B3-ax.txt").write_text(text)
    fw, val = sidebar_pt(text)
    print(f"B3 png={W4}x{H4} filetreeFracW={fw} ptByFrac={(fw * W4 if fw else None)} splitter={val}")

def terminate():
    kp = subprocess.run(["pkill", "-f", "E2E/finalverify/Quill.app/Contents/MacOS/Quill"], capture_output=True, text=True)
    print(f"terminate pkill rc={kp.returncode} {kp.stderr.strip()[:150]}")
    time.sleep(1.5)

def boot():
    d, rc, raw = argent("boot-device", "--macosAppPath", APP, timeout=180)
    print(f"boot rc={rc} {raw[:200]}")
    time.sleep(0.5)

def loop_shots(prefix, url, n=24, interval=0.35):
    d = SHOTS / prefix; d.mkdir(exist_ok=True)
    open_url(url)
    t0 = time.time()
    for i in range(n):
        path = d / f"f{i:02d}.png"
        dd, rc, raw = argent("screenshot", "--udid", DEV, "--scale", "1.0", "--includeImageInContext", "false", "--out", str(path), timeout=60)
        print(f"loop {prefix} f{i:02d} t={time.time() - t0:.1f}s rc={rc} exists={path.exists()}")
        time.sleep(interval)
    return [x for x in sorted(d.glob("f*.png")) if x.exists()]

def frame_stats(paths):
    from PIL import Image
    import statistics
    for p in paths:
        im = Image.open(p).convert("L")
        px = list(im.resize((160, 100)).getdata())
        print(f"frame {p.name} meanLum={sum(px) / len(px):.1f} stdev={statistics.pstdev(px):.1f}")

def cmd_indexing():
    terminate(); boot()
    d = SHOTS / "F7-loop"; d.mkdir(exist_ok=True)
    for old in d.glob("f*.png"):
        old.unlink()
    open_url("file://" + f"{FIX}/big")
    t0 = time.time()
    caught = False
    finder_ready = False
    typed = False
    for i in range(40):
        try:
            text = desc()
        except Exception as e:
            print(f"F7 iter{i} t={time.time() - t0:.1f}s desc err {e}"); time.sleep(0.3); continue
        idx = "finder.indexing" in text or "Indexing Files" in text
        rows_present = "finder.row" in text
        finder_open = "Find a file by name" in text
        print(f"F7 iter{i} t={time.time() - t0:.1f}s indexing={idx} rows={rows_present} finderOpen={finder_open}")
        if idx:
            caught = True
            (SHOTS / "F7-indexing-ax.txt").write_text(text)
            shot("F7-indexing")
            print("F7 indexing state captured")
            break
        if not finder_open:
            try:
                menu("File", "Open Quickly…")
            except Exception as e:
                print(f"F7 menu err {e}")
            time.sleep(0.3)
            continue
        if finder_open and not typed:
            finder_ready = True
            try:
                keyboard(text="ZZBigMarker", delay_ms=60)
                typed = True
                print("F7 query typed")
            except Exception as e:
                print(f"F7 type err {e}")
            time.sleep(0.2)
            continue
        if rows_present and typed:
            print("F7 results present without indexing state in AX")
            path = d / f"f{i:02d}.png"
            argent("screenshot", "--udid", DEV, "--scale", "1.0", "--includeImageInContext", "false", "--out", str(path), timeout=60)
            break
        time.sleep(0.25)
    time.sleep(2.0)
    shot("F7-after")
    text = desc(); (SHOTS / "F7-after-ax.txt").write_text(text)
    print(f"F7 caught={caught} finderReady={finder_ready} typed={typed}")

def cmd_firstopen():
    open_project(f"{FIX}/big")
    time.sleep(1.5)
    open_finder(); paste("ZZBigMarker")
    wait_desc(lambda t, r: "ZZBigMarker0001" in t, 15, "big marker row")
    keyboard(key="enter"); time.sleep(2.0)
    text = desc()
    print(f"O1 setup tab present={'editor.tab' in text}")
    terminate(); boot()
    paths = loop_shots("O1-loop", "file://" + f"{FIX}/big", n=26, interval=0.3)
    print("O1 frame stats:"); frame_stats(paths)
    wait_desc(lambda t, r: "editor.tab" in t or "ZZBigMarker" in t, 20, "restored tab")
    time.sleep(1.0)
    shot("O2-loaded-same-window")
    text = desc(); (SHOTS / "O2-loaded-ax.txt").write_text(text)
    print(f"O2 tab={'editor.tab' in text}")
    terminate(); boot()
    paths = loop_shots("O3-loop", "file://" + f"{FIX}/big", n=18, interval=0.3)
    print("O3 frame stats:"); frame_stats(paths)
    time.sleep(1.0)
    shot("O3-warm-settled")

def cmd_o4():
    terminate()
    print("delete e2e domain:", defaults("delete", BUNDLE))
    boot()
    time.sleep(1.0)
    loop_shots("O4-loop", "file://" + f"{FIX}/nongit", n=4, interval=0.5)
    shot("O4-fresh-settled")
    text = desc(); (SHOTS / "O4-ax.txt").write_text(text)
    print(f"O4 welcome={'welcome.screen' in text} loading={'workspace.loadingProject' in text or 'Loading project' in text}")
    for line in text.splitlines():
        if "welcome" in line or "Loading" in line or "No File" in line:
            print("  ", line.strip()[:220])

def changes_header_footer(text):
    lines = []
    for line in text.splitlines():
        if "git.changes" in line and ("changed files" in line or "changes" in line or "footer" in line or "of " in line):
            lines.append(line.strip()[:260])
        if "changed files" in line:
            lines.append(line.strip()[:260])
    for l in dict.fromkeys(lines):
        print("HF:", l)
    return lines

def cmd_changes():
    import shutil
    proj = f"{FIX}/changes"
    lg = subprocess.run(["git", "-C", proj, "log", "--oneline"], capture_output=True, text=True)
    commits_before = len([l for l in lg.stdout.splitlines() if l.strip()])
    print(f"C fixture commits before={commits_before} log={lg.stdout.strip()!r}")
    open_project(proj)
    time.sleep(1.2)
    tap_pdf("Changes"); time.sleep(1.5)
    wait_desc(lambda t, r: "git.changes" in t, 15, "changes list")
    text = desc(); rows = parse(text)
    print("C3 unfiltered header/footer:"); changes_header_footer(text)
    ch_first = [r for r in rows if r["id"].startswith("git.change.") and r["w"] > 0]
    print(f"C3 top visible rows={len(ch_first)} first={[c['id'] for c in ch_first[:3]]} last={[c['id'] for c in ch_first[-3:]]}")
    if ch_first:
        print(f"C3 rowH pt={ch_first[0]['h'] * 800:.1f} (frame frac h={ch_first[0]['h']})")
    shot("C3-unfiltered-top")
    scroll = [r for r in rows if r["id"] == "git.changes" and r["w"] > 0]
    cx = (scroll[0]["x"] + scroll[0]["w"] / 2) if scroll else 0.1
    cy = (scroll[0]["y"] + scroll[0]["h"] / 2) if scroll else 0.5
    prev_ids = None
    for i in range(8):
        d, rc, raw = argent("gesture-scroll", "--udid", DEV, "--x", f"{cx:.3f}", "--y", f"{cy:.3f}", "--deltaY", "0.95")
        time.sleep(0.7)
        text = desc(); rows = parse(text)
        ids = sorted(r["id"] for r in rows if r["id"].startswith("git.change."))
        print(f"C3 scroll{i} rc={rc} visible={len(ids)} first={ids[0] if ids else None} last={ids[-1] if ids else None}")
        if ids == prev_ids:
            break
        prev_ids = ids
    shot("C3-unfiltered-bottom")
    text = desc(); print("C3 bottom header/footer:"); changes_header_footer(text)
    rows = parse(text)
    ff = [r for r in rows if "AXTextField" in r["line"] and "navigator.filter" in r["id"]]
    print(f"C1 filter field: {[f['line'][:160] for f in ff]}")
    if ff:
        tap_el(ff[0]); time.sleep(0.4)
        paste("Modified07"); time.sleep(1.2)
    wait_desc(lambda t, r: "git.change.Sources/Modified07.swift" in t, 10, "filtered row")
    text = desc(); rows = parse(text)
    print("C1 filtered header/footer:"); changes_header_footer(text)
    filt = [r for r in rows if r["id"].startswith("git.change.") and r["w"] > 0]
    print(f"C1 filtered rows={[(c['id'], round(c['h'] * 800, 1)) for c in filt]}")
    listarea = [r for r in rows if r["id"] == "git.changes"]
    (SHOTS / "C1-filtered-ax.txt").write_text(text)
    if listarea:
        print(f"C1 listArea frac={listarea[0]['x']:.3f},{listarea[0]['y']:.3f},{listarea[0]['w']:.3f},{listarea[0]['h']:.3f} heightPt={listarea[0]['h'] * 800:.1f}")
    if filt:
        tap_el(filt[0]); time.sleep(0.8)
    shot("C1-filtered-one")
    text = desc(); (SHOTS / "C1-filtered-selected-ax.txt").write_text(text)
    rows = parse(text)
    filt = [r for r in rows if r["id"].startswith("git.change.") and r["w"] > 0]
    if filt:
        print(f"C1 selected row frame={filt[0]['line'][:240]}")
    print("C2 commit area lines:")
    for line in text.splitlines():
        if "git.commit" in line:
            print(" ", line.strip()[:240])
    shot("C2-commit-empty")
    msg = [r for r in rows if "git.commit.message" in r["id"] and r["w"] > 0]
    if msg:
        tap_el(msg[0]); time.sleep(0.4)
        keyboard(text="C2 test message", delay_ms=60); time.sleep(0.8)
    text = desc()
    for line in text.splitlines():
        if "git.commit.button" in line:
            print("C2 typed button:", line.strip()[:240])
    shot("C2-commit-typed")
    keyboard(key="command+a"); keyboard(key="backspace"); time.sleep(0.8)
    text = desc()
    for line in text.splitlines():
        if "git.commit.button" in line:
            print("C2 cleared button:", line.strip()[:240])
    shot("C2-commit-cleared")
    lg2 = subprocess.run(["git", "-C", proj, "log", "--oneline"], capture_output=True, text=True)
    commits_after = len([l for l in lg2.stdout.splitlines() if l.strip()])
    print(f"C2 commits before={commits_before} after={commits_after} (must be equal, no commit created)")

if __name__ == "__main__":
    fn = {"finder1": cmd_finder1, "f2": cmd_f2, "pdf1": cmd_pdf1, "diff": cmd_diff,
          "font18": cmd_font18, "gitinit": cmd_gitinit, "severity": cmd_severity,
          "sidebar": cmd_sidebar, "indexing": cmd_indexing, "firstopen": cmd_firstopen,
          "o4": cmd_o4, "changes": cmd_changes}[sys.argv[1]]
    fn()
    print("PHASE_DONE", sys.argv[1])
