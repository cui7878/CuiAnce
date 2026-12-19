#!/usr/bin/env python3
import json, os, re, sys
from PIL import Image
import numpy as np

SHOTS = sys.argv[1]
# hex-mod route2 baseline: --baseline-only 只跑基线面门（上游原版面）；
# mod 面门记 skip-not-baseline 不计红（M0 基线红清单口径）。
BASELINE_ONLY = "--baseline-only" in sys.argv[2:]
results = []
def gate(name, ok, detail, section="A"):
    results.append({"gate": name, "pass": bool(ok), "detail": detail, "section": section})
    print(f"{'PASS' if ok else 'FAIL'} [{section}] {name}: {detail}")

def skip(name, detail="skip-not-baseline: mod surface, not in route2 M0 baseline", section="skip"):
    results.append({"gate": name, "pass": True, "skip": True, "detail": detail, "section": section})
    print(f"SKIP [{section}] {name}: {detail}")

def geo(name):
    p = os.path.join(SHOTS, f"geo-{name}.json")
    if not os.path.exists(p): return {}
    try: return json.load(open(p))
    except Exception: return {}

def img(name):
    p = os.path.join(SHOTS, name)
    return Image.open(p).convert("RGB") if os.path.exists(p) else None

def scale_for(g, im):
    sw = g.get("screenWidth") or 0
    return (im.width / sw) if sw else 2.0

def sample(im, pt, s, rad=5):
    x, y = int(pt[0]*s), int(pt[1]*s)
    box = im.crop((max(0,x-rad), max(0,y-rad), min(im.width,x+rad+1), min(im.height,y+rad+1)))
    a = np.array(box).reshape(-1,3)
    return tuple(int(v) for v in np.median(a, axis=0))

def sample_rect_center(im, rect, s, rad=4):
    cx, cy = rect[0]+rect[2]/2, rect[1]+rect[3]/2
    return sample(im, (cx, cy), s, rad)

# Gate 1 inner full-bleed (main app home on true inner display: native
# 2853x2007 or 2007x2853, rendered content reaches all edges, not black)
im = img("main-inner-home.png")
if im:
    a = np.array(im)
    edge = np.concatenate([a[:, :max(2,im.width//50)].reshape(-1,3), a[:, -max(2,im.width//50):].reshape(-1,3),
                           a[:max(2,im.height//50), :].reshape(-1,3), a[-max(2,im.height//50):, :].reshape(-1,3)])
    black_frac = float((edge.sum(axis=1) < 30).mean())
    dims_ok = (im.width, im.height) in [(2853, 2007), (2007, 2853)]
    gate("1-inner-fullbleed", dims_ok and black_frac < 0.05 and float(a.mean()) > 10,
         f"png={im.width}x{im.height} dimsOk={dims_ok} edgeBlackFrac={black_frac:.3f} mean={float(a.mean()):.1f}")
else:
    gate("1-inner-fullbleed", False, "main-inner-home.png missing")

# Gate 2 key colour
gc = geo("kb-inner-cocoa"); imc = img("kb-inner-cocoa.png")
go = geo("kb-keycolor-off"); imo = img("kb-keycolor-off.png")
gb = geo("kb-keycolor-burgundy"); imb = img("kb-keycolor-burgundy.png")
if BASELINE_ONLY:
    skip("2-keycolor-cocoa"); skip("2b-keycolor-off"); skip("2c-keycolor-burgundy")
elif imc and gc.get("keyPoint") and gc.get("gapPoint"):
    s = scale_for(gc, imc)
    key = sample(imc, gc["keyPoint"], s, rad=6)
    gap = sample(imc, gc["gapPoint"], s, rad=3)
    key_ok = all(abs(key[i]-t) <= 3 for i,t in enumerate((0x2D,0x15,0x09)))
    gap_ok = abs(gap[0]-gap[1]) <= 6 and abs(gap[1]-gap[2]) <= 8
    gate("2-keycolor-cocoa", key_ok and gap_ok and gc.get("keyColorName")=="cocoa",
         f"key={key} target=(45,21,9) gap={gap} name={gc.get('keyColorName')}")
    if imo and go.get("gapPoint") and go.get("keyPoint"):
        so = scale_for(go, imo)
        gapo = sample(imo, go["gapPoint"], so, rad=3)
        keyo = sample(imo, go["keyPoint"], so, rad=6)
        same = all(abs(gap[i]-gapo[i]) <= 4 for i in range(3))
        syskey = all(v >= 235 for v in keyo)
        gate("2b-keycolor-off", same and syskey and go.get("keyColorName")=="off",
             f"offKey={keyo} offGap={gapo} gapSame={same}")
    else:
        gate("2b-keycolor-off", False, "off shot/geo missing")
    if imb and gb.get("keyPoint"):
        sb = scale_for(gb, imb)
        keyb = sample(imb, gb["keyPoint"], sb, rad=6)
        gate("2c-keycolor-burgundy", all(abs(keyb[i]-t) <= 6 for i,t in enumerate((0x80,0x00,0x20))),
             f"key={keyb} target=(128,0,32)")
else:
    gate("2-keycolor-cocoa", False, "cocoa shot/geo missing")

# Gate 3 dual-row
g = geo("kb-inner-bilingual")
if BASELINE_ONLY: skip("3-dualrow")
else: gate("3-dualrow", (g.get("dualRowVisibleCount") or 0) >= 1 and (g.get("translationsCount") or 0) >= 1 and (g.get("candidateCount") or 0) >= 2,
     f"dual={g.get('dualRowVisibleCount')} trans={g.get('translationsCount')} cand={g.get('candidateCount')}")

# Gate 5 candidates persist
gr = geo("kb-cand-retype"); ge = geo("kb-cand-english")
gate("5-candidates-persist", (gr.get("candidateCount") or 0) >= 1 and (gr.get("visibleCandidateCount") or 0) >= 1 and len(ge.get("suggestionTexts") or []) >= 1,
     f"retype cand={gr.get('candidateCount')} vis={gr.get('visibleCandidateCount')} english suggestions={ge.get('suggestionTexts')}")

# Gate 4 height
g130 = geo("kb-height-130"); g070 = geo("kb-height-070")
h130, h070 = g130.get("keyboardHeight") or 0, g070.get("keyboardHeight") or 0
ratio = (h130/h070) if h070 else 0
if BASELINE_ONLY: skip("4-height-slider")
else: gate("4-height-slider", abs((g130.get("heightScale") or 0)-1.3) < 0.01 and abs((g070.get("heightScale") or 0)-0.7) < 0.01 and 1.6 < ratio < 2.1,
     f"scale130={g130.get('heightScale')} scale070={g070.get('heightScale')} h130={h130} h070={h070} ratio={ratio:.2f}")

# Gate 8 fold forms
gt = geo("kb-fold-t9"); gf = geo("kb-fold-full"); gu = geo("kb-unfold-full")
if BASELINE_ONLY: skip("8-fold-forms")
else: gate("8-fold-forms", gt.get("t9Active") is True and gf.get("t9Active") is False and gu.get("t9Active") is False,
     f"foldT9={gt.get('t9Active')} foldFull={gf.get('t9Active')} unfoldFull={gu.get('t9Active')} foldedForm={gt.get('foldedForm')} unfoldedForm={gu.get('unfoldedForm')}")

# Toolbar 6 pinned
gi = geo("kb-tools6-inner"); gfo = geo("kb-tools6-fold")
pinned = gi.get("shownTools") or []
shown_f = gfo.get("shownTools") or []; over_f = gfo.get("overflowTools") or []
pinned_shown = [t for t in shown_f if t in pinned]; pinned_over = [t for t in over_f if t in pinned]
if BASELINE_ONLY: skip("toolbar-6pinned")
else: gate("toolbar-6pinned", len(pinned) == 6 and len(pinned_shown) + len(pinned_over) == 6 and len(pinned_over) >= 1,
     f"pinned={pinned} foldShown={shown_f} foldOverflow={over_f} pinnedOverflow={pinned_over}")

# Settings panel presence (two-column judged visually + geo present)
gs = geo("panel-settings")
if BASELINE_ONLY: skip("settings-panel")
else: gate("settings-panel", bool(gs) and img("panel-settings.png") is not None and img("panel-settings-bottom.png") is not None,
     f"geoKeys={len(gs)} layout={gs.get('layoutWidth')}x{gs.get('layoutHeight')}")

# hex-mod v5 patch38: 设置行点击门——5 行逐行激活后 settingsPath 必须到达目标页
for _mode in ("inner", "fold"):
    _ok = True; _detail = []
    for _page in (("dictation", "keyboard", "privacy", "experiments") if BASELINE_ONLY else ("dictation", "keyboard", "privacy", "experiments", "transfer")):
        _g = geo(f"settings-tap-{_page}-{_mode}")
        _hit = (_g.get("settingsTapFound") is True and _g.get("settingsTapActivated") is True
                and _g.get("settingsPathAfter") == [_page]
                and img(f"settings-tap-{_page}-{_mode}.png") is not None)
        _ok = _ok and _hit
        _detail.append(f"{_page}:found={_g.get('settingsTapFound')} act={_g.get('settingsTapActivated')} path={_g.get('settingsPathAfter')} rowH={_g.get('settingsRowHeight')}")
    gate(f"settings-row-tap-{_mode}", _ok, " | ".join(_detail))

# hex-mod v5 patch38: 双候选点击门——英文行上屏 hello、中文行上屏你好（双态）
for _mode in ("inner", "fold"):
    _en = geo(f"kb-bilingual-en-{_mode}"); _zh = geo(f"kb-bilingual-zh-{_mode}")
    if BASELINE_ONLY: skip(f"bilingual-tap-{_mode}")
    else: gate(f"bilingual-tap-{_mode}",
         _en.get("bilingualTapHit") is True and _en.get("fieldText") == "hello"
         and _zh.get("bilingualTapHit") is True and _zh.get("fieldText") == "你好"
         and img(f"kb-bilingual-en-{_mode}.png") is not None and img(f"kb-bilingual-zh-{_mode}.png") is not None,
         f"en hit={_en.get('bilingualTapHit')} field={_en.get('fieldText')!r} | zh hit={_zh.get('bilingualTapHit')} field={_zh.get('fieldText')!r}")

# hex-mod v5 patch38: 空格滑动选候选门——右滑高亮右移、抬起上屏高亮词、
# 下滑进英文行上屏译文、无候选时空格滑动仍移光标。
for _mode in ("inner", "fold"):
    _g = geo(f"kb-space-select-{_mode}")
    if BASELINE_ONLY: skip(f"space-select-{_mode}")
    else: gate(f"space-select-{_mode}",
         (_g.get("spaceHighlightIndex") or -1) >= 1 and _g.get("spaceHighlightRow") == 0
         and img(f"kb-space-select-{_mode}.png") is not None,
         f"highlight={_g.get('spaceHighlightIndex')} row={_g.get('spaceHighlightRow')} texts={_g.get('spaceCandidateTexts')}")
    _g = geo(f"kb-space-select-commit-{_mode}")
    _texts = _g.get("spaceCandidateTexts") or []
    _hi = _g.get("spaceHighlightBeforeLiftIndex") or -1
    if BASELINE_ONLY: skip(f"space-select-commit-{_mode}")
    else: gate(f"space-select-commit-{_mode}",
         _hi >= 1 and _hi < len(_texts) and _g.get("fieldText") == _texts[_hi]
         and img(f"kb-space-select-commit-{_mode}.png") is not None,
         f"field={_g.get('fieldText')!r} hi={_hi} texts={_texts}")
    _g = geo(f"kb-space-select-en-{_mode}")
    if BASELINE_ONLY: skip(f"space-select-en-{_mode}")
    else: gate(f"space-select-en-{_mode}",
         _g.get("spaceHighlightRow") == 1 and (_g.get("spaceHighlightIndex") or -1) >= 0
         and img(f"kb-space-select-en-{_mode}.png") is not None,
         f"highlight={_g.get('spaceHighlightIndex')} row={_g.get('spaceHighlightRow')} translations={_g.get('spaceCandidateTranslations')}")
    _g = geo(f"kb-space-select-en-commit-{_mode}")
    _texts = _g.get("spaceCandidateTexts") or []
    _tr = _g.get("spaceCandidateTranslations") or {}
    _hi = _g.get("spaceHighlightBeforeLiftIndex") or -1
    _expected = _tr.get(_texts[_hi]) if 0 <= _hi < len(_texts) else None
    if BASELINE_ONLY: skip(f"space-select-en-commit-{_mode}")
    else: gate(f"space-select-en-commit-{_mode}",
         _g.get("spaceHighlightBeforeLiftRow") == 1 and _expected is not None
         and _g.get("fieldText") == _expected
         and img(f"kb-space-select-en-commit-{_mode}.png") is not None,
         f"field={_g.get('fieldText')!r} expected={_expected!r} hi={_hi} row={_g.get('spaceHighlightBeforeLiftRow')}")
    _g = geo(f"kb-space-cursor-{_mode}")
    gate(f"space-cursor-{_mode}",
         _g.get("fieldText") == "你好世界" and (_g.get("cursorLocation") or 99) < 4
         and img(f"kb-space-cursor-{_mode}.png") is not None,
         f"field={_g.get('fieldText')!r} cursor={_g.get('cursorLocation')}")

# hex-mod v5 patch38: 设置面板普查门——逐行无重叠、内容不裁切、双列表头对齐、滚到底末行完整可见
for _mode, _imgs in (("inner", ["panel-settings.png", "panel-settings-mid.png", "panel-settings-bottom.png"]),
                     ("fold", ["panel-settings-fold.png", "panel-settings-fold-mid.png", "panel-settings-fold-bottom.png"])):
    _g = geo("panel-settings" if _mode == "inner" else "panel-settings-fold")
    if BASELINE_ONLY: skip(f"settings-census-{_mode}")
    else: gate(f"settings-census-{_mode}",
         _g.get("settingsCensus_overlaps") == 0
         and (_g.get("settingsCensus_minSlack") or -99) >= -0.5
         and (_g.get("settingsCensus_headerTopDelta") or 99) <= 0.5
         and _g.get("settingsCensus_lastRowVisible") is True
         and (_g.get("settingsCensus_rowsChecked") or 0) >= 60
         and all(img(i) is not None for i in _imgs),
         f"overlaps={_g.get('settingsCensus_overlaps')} minSlack={_g.get('settingsCensus_minSlack')} headerDelta={_g.get('settingsCensus_headerTopDelta')} lastRow={_g.get('settingsCensus_lastRowVisible')} rows={_g.get('settingsCensus_rowsChecked')} twoCol={_g.get('settingsCensus_twoColumn')}")

# hex-mod v5 patch38: 发送到电脑门——传输面板出现、含地址/令牌/发送按钮、发送触发且不打开设置面板
for _mode in ("inner", "fold"):
    _g = geo(f"kb-sendpc-{_mode}")
    if BASELINE_ONLY: skip(f"sendpc-panel-{_mode}")
    else: gate(f"sendpc-panel-{_mode}",
         _g.get("sendpcPanelVisible") is True and _g.get("sendpcHasAddress") is True
         and _g.get("sendpcHasToken") is True and _g.get("sendpcHasSend") is True
         and _g.get("sendpcTapHit") is True and _g.get("sendpcAttempted") is True
         and _g.get("sendpcSettingsPanelVisible") is not True
         and (_g.get("sendpcStatus") or "") not in ("", "已配置，点发送", "填电脑地址和令牌后点发送")
         and img(f"kb-sendpc-{_mode}.png") is not None,
         f"panel={_g.get('sendpcPanelVisible')} addr={_g.get('sendpcHasAddress')} token={_g.get('sendpcHasToken')} send={_g.get('sendpcHasSend')} tap={_g.get('sendpcTapHit')} attempted={_g.get('sendpcAttempted')} status={_g.get('sendpcStatus')!r} settingsPanel={_g.get('sendpcSettingsPanelVisible')}")

# Clipboard code pin presence
gcode = geo("kb-code")
gate("clipboard-code", img("kb-code.png") is not None and bool(gcode), f"field={gcode.get('fieldText')!r} cand={gcode.get('candidateCount')}")

# Gate 9 return-send
grs = geo("kb-return-send"); grd = geo("kb-return-default"); grc = geo("kb-return-commit"); gro = geo("kb-return-off")
if BASELINE_ONLY:
    # 基线回车：上游 ReturnKeyStyle 符号态（send=arrow.up 动作键、default=return、
    # 组词回车上屏原文 nihao 且组词结束）；回车发送开关是 M10 面，不在基线。
    gate("9-return-baseline", grs.get("returnKeyText")=="arrow.up" and grs.get("returnKeyIsAction") is True
         and grd.get("returnKeyText")=="return" and grd.get("returnKeyIsAction") is False
         and grc.get("fieldText")=="nihao" and grc.get("composing") is False,
         f"send={grs.get('returnKeyText')!r}/{grs.get('returnKeyIsAction')} default={grd.get('returnKeyText')!r}/{grd.get('returnKeyIsAction')} commitField={grc.get('fieldText')!r} composing={grc.get('composing')}")
else: gate("9-return-send", grs.get("returnKeyText")=="发送" and grs.get("returnKeyIsAction") is True and grs.get("returnSendEnabled") is True
     and grd.get("returnKeyText")=="" and grc.get("fieldText")=="nihao" and grc.get("composing") is False
     and gro.get("returnKeyText")=="" and gro.get("returnSendEnabled") is False,
     f"send={grs.get('returnKeyText')!r}/{grs.get('returnKeyIsAction')} default={grd.get('returnKeyText')!r} commitField={grc.get('fieldText')!r} composing={grc.get('composing')} off={gro.get('returnKeyText')!r}/{gro.get('returnSendEnabled')}")

# Gate 10 voice two states
gvb = geo("kb-voice-bar"); imvb = img("kb-voice-bar.png")
well = gvb.get("voiceWell") or [0,0,0,0]; panel = gvb.get("voicePanel") or [0,0,1,1]
cancel = gvb.get("voiceCancel") or [0,0,0,0]; done = gvb.get("voiceDone") or [0,0,0,0]
red_ok = False; red_px = None
if imvb and done[2] > 0:
    red_px = sample_rect_center(imvb, done, scale_for(gvb, imvb), rad=3)
    red_ok = red_px[0] > 170 and red_px[1] < 100 and red_px[2] < 100
gate("10a-voice-bar", gvb.get("showsRecording") is True and gvb.get("liveTypesIntoField") is True and gvb.get("liveShowsPreview") is False
     and abs((gvb.get("planeAlpha") or 0)-1) < 0.01 and well[2] > panel[2]*0.5 and gvb.get("voiceDoneAccent") is True
     and done[0] > cancel[0] and gvb.get("dictationStreamedBeforeStop") is True and "你好世界" in (gvb.get("fieldText") or "") and (red_ok or BASELINE_ONLY),
     f"rec={gvb.get('showsRecording')} types={gvb.get('liveTypesIntoField')} preview={gvb.get('liveShowsPreview')} planeAlpha={gvb.get('planeAlpha')} wellW={well[2]} panelW={panel[2]} doneAccent={gvb.get('voiceDoneAccent')} doneX={done[0]} cancelX={cancel[0]} streamed={gvb.get('dictationStreamedBeforeStop')} field={gvb.get('fieldText')!r} donePx={red_px}")

gvp = geo("kb-voice-preview"); gvpw = geo("kb-voice-preview-words")
gate("10b-voice-preview", gvp.get("liveShowsPreview") is True and abs((gvp.get("planeAlpha") if gvp.get("planeAlpha") is not None else 1)) < 0.01
     and ("聆听" in (gvp.get("voicePlaceholder") or "") or "Listening" in (gvp.get("voicePlaceholder") or "")) and gvp.get("voiceGlobe") is True
     and (gvp.get("voicePreviewFrame") or [0,0,0,0])[3] > 100
     and "你好" in (gvpw.get("voicePlaceholder") or ""),
     f"preview={gvp.get('liveShowsPreview')} planeAlpha={gvp.get('planeAlpha')} placeholder={gvp.get('voicePlaceholder')!r} globe={gvp.get('voiceGlobe')} frame={gvp.get('voicePreviewFrame')} wordsLabel={gvpw.get('voicePlaceholder')!r}")

gvbf = geo("kb-voice-bar-fold"); gvpf = geo("kb-voice-preview-fold")
gate("10c-voice-fold", gvbf.get("showsRecording") is True and gvbf.get("liveTypesIntoField") is True and gvpf.get("liveShowsPreview") is True,
     f"foldBar rec={gvbf.get('showsRecording')} types={gvbf.get('liveTypesIntoField')} foldPreview={gvpf.get('liveShowsPreview')}")

# Gate 7 dictation latency
gd = geo("kb-dictation")
gate("7-dictation-latency", (gd.get("dictationFirstInsertMs") or -1) >= 0 and gd.get("dictationStreamedBeforeStop") is True and gd.get("dictationFinalText")=="你好世界。",
     f"firstInsertMs={gd.get('dictationFirstInsertMs')} streamed={gd.get('dictationStreamedBeforeStop')} final={gd.get('dictationFinalText')!r}")

# Gate 6 CPU
cpu = {}
p = os.path.join(SHOTS, "cpu.txt")
if os.path.exists(p):
    for line in open(p):
        m = re.match(r"cpu_pct (\w+) ([\d.]+)", line.strip())
        if m: cpu[m.group(1)] = float(m.group(2))
gate("6-heat-cpu", cpu.get("idle", 99) <= 3 and cpu.get("typing", 99) <= 40 and cpu.get("dictation", 99) <= 40,
     f"cpu={cpu}")

# Gate 11 calculator (patch28)
gci = geo("kb-calc-inner"); gcf = geo("kb-calc-fold")
if BASELINE_ONLY: skip("11a-calc-inner")
else: gate("11a-calc-inner", gci.get("calcAllKeysInBounds") is True and gci.get("calcRowCount")==6
     and (gci.get("calcRowHeight") or 0) >= 44
     and all(v is True for v in (gci.get("calcTapHits") or {}).values()) and len(gci.get("calcTapHits") or {}) == 6
     and (gci.get("calcTapExpressions") or {}).get("=") == "8" and (gci.get("calcFieldAfterInsert") or gci.get("fieldText")) == "10-2=8"
     and all((v or 0) >= 44 for v in (gci.get("calcKeyHeights") or {}).values())
     and abs((gci.get("calcContentWidth") or 0)-560) < 1 and (gci.get("calcDisplayHeight") or 99) <= 50
     and (gci.get("calcTapExpressions") or {}).get("2")=="10-2" and gci.get("calcResultText")=="= 8"
     and (gci.get("calcPanelHeight") or 0) <= (gci.get("keyboardHeight") or 0) + 1,
     f"inBounds={gci.get('calcAllKeysInBounds')} rows={gci.get('calcRowCount')} rowH={gci.get('calcRowHeight')} contentW={gci.get('calcContentWidth')} displayH={gci.get('calcDisplayHeight')} expr={gci.get('calcExpression')!r} result={gci.get('calcResultText')!r} panelH={gci.get('calcPanelHeight')} kbH={gci.get('keyboardHeight')}")
if BASELINE_ONLY: skip("11b-calc-fold")
else: gate("11b-calc-fold", gcf.get("calcAllKeysInBounds") is True and gcf.get("calcRowCount")==6
     and (gcf.get("calcRowHeight") or 0) >= 44
     and all(v is True for v in (gcf.get("calcTapHits") or {}).values()) and len(gcf.get("calcTapHits") or {}) == 6
     and (gcf.get("calcTapExpressions") or {}).get("=") == "8" and (gcf.get("calcFieldAfterInsert") or gcf.get("fieldText")) == "10-2=8"
     and all((v or 0) >= 44 for v in (gcf.get("calcKeyHeights") or {}).values())
     and (gcf.get("calcTapExpressions") or {}).get("2")=="10-2" and gcf.get("calcResultText")=="= 8",
     f"inBounds={gcf.get('calcAllKeysInBounds')} rows={gcf.get('calcRowCount')} rowH={gcf.get('calcRowHeight')} expr={gcf.get('calcExpression')!r} result={gcf.get('calcResultText')!r}")
gcc = geo("kb-calc-candidate"); gccf = geo("kb-calc-candidate-fold")
if BASELINE_ONLY: skip("11c-calc-candidate")
else: gate("11c-calc-candidate", gcc.get("calcCandidate")=="10-2=8" and gcc.get("fieldText")=="8"
     and gccf.get("calcCandidate")=="10-2=8" and gccf.get("fieldText")=="8",
     f"inner cand={gcc.get('calcCandidate')!r} field={gcc.get('fieldText')!r} fold cand={gccf.get('calcCandidate')!r} field={gccf.get('fieldText')!r}")

# Gate 12 experiments battery (patch29)
gexp = geo("kb-experiments")
exps = gexp.get("experiments") or {}
expected = ["korean","pinyin","swipeMore","germanSpatial","commaPeriod","dvorakPunctuation","quickAccents",
            "twoThumb","deletesSwiped","numberRow","joinsUnfolded","adaptiveTouch","adaptiveReset",
            "learnsPerLanguage","twoLanguage","voiceIsolation","hinglish","greeklish","multilingual",
            "aiCleanup","hideSuggestions","emojiShortcodes","swipeTyping","emojiLetters","bilingual","pinyinClear"]
failed = []
for name in expected:
    e = exps.get(name) or {}
    if not (e.get("on") is True and e.get("off") is True and e.get("behavior") is True):
        failed.append(f"{name}:{e}")
if BASELINE_ONLY: skip("12-experiments")
else: gate("12-experiments", not failed and len(exps) >= len(expected),
     f"items={len(exps)}/{len(expected)} failed={failed}")
gjoin_on = geo("kb-join-on"); gjoin_off = geo("kb-join-off")
if BASELINE_ONLY: skip("12b-join-split")
else: gate("12b-join-split", gjoin_on.get("split") is False and gjoin_off.get("split") is True,
     f"joinOn split={gjoin_on.get('split')} joinOff split={gjoin_off.get('split')}")


# ============================================================
# hex-mod v5 patch39a 新增门：A 清单逐项 + B 九项 + 普查逐项
# ============================================================

# 计算器第二算式（extra，低优先级）：(1.5+2)×3 完整上屏（键面 × 为计算器实际语法）
for _mode, _g in (("inner", gci), ("fold", gcf)):
    if BASELINE_ONLY: skip(f"11d-calc-second-{_mode}")
    else: gate(f"11d-calc-second-{_mode}",
         _g.get("calcSecondField") == "(1.5+2)×3=10.5" and (_g.get("calcSecondResult") or "").endswith("10.5"),
         f"secondField={_g.get('calcSecondField')!r} secondResult={_g.get('calcSecondResult')!r} secondExpr={_g.get('calcSecondExpression')!r}",
         section="extra-calculator")

# ---- 普查逐项门：每 item 一门 + 每面 summary 门（EXPECTED_MIN 钉死防缩水）----
EXPECTED_MIN = {
    "census-keys-inner": 85, "census-keys-fold": 85, "census-keys-t9": 15,
    "census-strip-inner": 8, "census-strip-fold": 12,
    "census-candidates-inner": 12, "census-candidates-fold": 12,
    "census-kbsettings-inner": 85, "census-kbsettings-fold": 85,
    "census-calc-inner": 23, "census-calc-fold": 23,
    "census-panels-inner": 20, "census-panels-fold": 20,
    "census-timing-inner": 5, "census-timing-fold": 5,
    "census-languages-inner": 100, "census-languages-fold": 100,
    "behavior-typing-inner": 6, "behavior-pinyin-inner": 5, "behavior-korean-inner": 2,
    "behavior-fields-number": 2, "behavior-fields-password": 2,
    "behavior-fields-url": 2, "behavior-fields-email": 2,
    "clipboard-census-inner": 7, "clipboard-census-fold": 7,
    "settings-census-dictation-inner": 15, "settings-census-dictation-fold": 15,
    "settings-census-keyboard-inner": 15, "settings-census-keyboard-fold": 15,
    "settings-census-privacy-inner": 5, "settings-census-privacy-fold": 5,
    "settings-census-experiments-inner": 24, "settings-census-experiments-fold": 24,
    "settings-census-transfer-inner": 5, "settings-census-transfer-fold": 5,
    "settings-census-home-inner": 10, "settings-census-home-fold": 10,
    "settings-census-onboarding-inner": 1,
}
DIRECT_WHITELIST = {"kb.key.hex", "kb.key.globe", "kb.key.dismiss", "kb.key.custom",
                    "kb.toolbar.hideKeyboard", "kb.more.hideKeyboard", "kb.strip.nextKeyboard",
                    "behavior.field-kind", "behavior.numeric-handoff", "behavior.field-extra-keys"}

def census_gates(shot_name):
    g = geo(shot_name)
    items = g.get("censusItems") or []
    summary = g.get("censusSummary") or {}
    surface = g.get("censusSurface") or shot_name
    mode = g.get("censusMode") or ""
    baseline = g.get("censusBaseline")
    for it in items:
        iid = it.get("id") or "?"
        ok = it.get("responded") is True
        if it.get("method") == "direct" and iid not in DIRECT_WHITELIST and not iid.startswith("kb.lang.") and not iid.startswith("kb.key."):
            ok = False
        detail = (f"feature={it.get('feature')} method={it.get('method')} hit={it.get('hit')} "
                  f"succ={it.get('successes')}/{it.get('attempts')} fail={it.get('failKind')} "
                  f"genStable={it.get('generationStable')} small={it.get('smallTarget')} :: {it.get('detail')}")
        gate(f"census:{surface}-{mode}:{iid}", ok, detail, section=str(it.get("feature") or "A"))
    failed = [it for it in items if it.get("responded") is not True]
    png_missing = []
    for it in failed:
        safe = (it.get("id") or "").replace("/", "_")
        if not os.path.exists(os.path.join(SHOTS, f"census-{surface}-{mode}-{safe}.png")):
            png_missing.append(it.get("id"))
    exp_min = EXPECTED_MIN.get(shot_name, 1)
    gate(f"census-summary:{shot_name}",
         len(items) >= exp_min and not (summary.get("missingIds") or []) and not (summary.get("unexpectedIds") or [])
         and not png_missing and img(f"{shot_name}.png") is not None,
         f"items={len(items)}/{exp_min} passed={summary.get('passed')} failed={len(failed)} "
         f"missing={summary.get('missingIds')} unexpected={summary.get('unexpectedIds')} "
         f"failPngMissing={png_missing} baseline={baseline}",
         section="census")
    return g

# hex-mod route2 baseline: 基线面 EXPECTED_MIN（条带芯片面/中文候选面按上游
# 控件数校准；strip-code 为验证码字段面；fields-code 补 code 字段）。
BASELINE_EXPECTED_MIN = {
    "census-keys-inner": 85, "census-keys-fold": 85,
    "census-strip-inner": 2, "census-strip-fold": 2, "census-strip-code-inner": 2,
    "census-candidates-inner": 10, "census-candidates-fold": 10,
    "census-panels-inner": 20, "census-panels-fold": 20,
    "census-timing-inner": 3, "census-timing-fold": 3,
    "census-languages-inner": 100, "census-languages-fold": 100,
    "behavior-typing-inner": 6, "behavior-pinyin-inner": 5, "behavior-korean-inner": 2,
    "behavior-fields-number": 2, "behavior-fields-password": 2,
    "behavior-fields-url": 2, "behavior-fields-email": 2, "behavior-fields-code": 2,
    "settings-census-dictation-inner": 15, "settings-census-dictation-fold": 15,
    "settings-census-keyboard-inner": 15, "settings-census-keyboard-fold": 15,
    "settings-census-privacy-inner": 5, "settings-census-privacy-fold": 5,
    "settings-census-experiments-inner": 24, "settings-census-experiments-fold": 24,
    "settings-census-home-inner": 10, "settings-census-home-fold": 10,
    "settings-census-onboarding-inner": 1,
}
if BASELINE_ONLY:
    EXPECTED_MIN = BASELINE_EXPECTED_MIN
    for _mod_shot in ("census-keys-t9", "census-kbsettings-inner", "census-kbsettings-fold",
                      "census-calc-inner", "census-calc-fold",
                      "clipboard-census-inner", "clipboard-census-fold",
                      "settings-census-transfer-inner", "settings-census-transfer-fold"):
        skip(f"census-summary:{_mod_shot}", section="census")

for _shot in sorted(EXPECTED_MIN):
    census_gates(_shot)

# ---- B1 简体拼音全流程（组字→候选→上屏→联想续打→删除重输，逐步断言）----
for _mode in ("inner", "fold"):
    _g = geo(f"kb-pinyin-flow-{_mode}")
    gate(f"B1-pinyin-flow-{_mode}",
         _g.get("flow_step1Composing") == "true" and (int(_g.get("flow_step1CandidateCount") or 0) >= 1)
         and _g.get("flow_step1FirstCandidate") == "你好" and _g.get("flow_step2Field") == "你好"
         and _g.get("flow_step3Composing") == "true" and _g.get("flow_step3FirstCandidate") == "世界"
         and _g.get("flow_step4Field") == "你好世界" and _g.get("flow_step5FieldAfterDelete") == "你好世"
         and (int(_g.get("flow_step6CandidateCount") or 0) >= 1),
         f"s1={_g.get('flow_step1Composing')}/{_g.get('flow_step1FirstCandidate')} s2={_g.get('flow_step2Field')!r} "
         f"s3={_g.get('flow_step3FirstCandidate')} s4={_g.get('flow_step4Field')!r} s5={_g.get('flow_step5FieldAfterDelete')!r} s6cand={_g.get('flow_step6CandidateCount')}",
         section="B1")

# ---- B2 离线翻译（T1-T10）----
_gp = geo("translate-panel-inner"); _gpc = geo("translate-panel-commit-inner")
if BASELINE_ONLY: skip("B2-T1-panel-language-picker")
else: gate("B2-T1-panel-language-picker", _gp.get("translate_panelVisible") == "true" and _gp.get("translate_hasLanguagePicker") == "true" and (int(_gp.get("translate_languageCount") or 0) >= 6),
     f"panel={_gp.get('translate_panelVisible')} picker={_gp.get('translate_hasLanguagePicker')} langs={_gp.get('translate_languageCount')}", section="B2")
if BASELINE_ONLY: skip("B2-T2-panel-collapse")
else: gate("B2-T2-panel-collapse", _gp.get("translate_hasCollapse") == "true",
     f"hasCollapse={_gp.get('translate_hasCollapse')} (微信式面板收起控件)", section="B2")
if BASELINE_ONLY: skip("B2-T3-panel-input-area")
else: gate("B2-T3-panel-input-area", _gp.get("translate_hasInputArea") == "true",
     f"hasInputArea={_gp.get('translate_hasInputArea')}", section="B2")
if BASELINE_ONLY: skip("B2-T4-panel-result-area")
else: gate("B2-T4-panel-result-area", _gp.get("translate_hasResultArea") == "true",
     f"hasResultArea={_gp.get('translate_hasResultArea')}", section="B2")
if BASELINE_ONLY: skip("B2-T5-panel-commit")
else: gate("B2-T5-panel-commit", _gp.get("translate_hasCommit") == "true" and _gpc.get("translate_commitField") == "hello",
     f"hasCommit={_gp.get('translate_hasCommit')} commitField={_gpc.get('translate_commitField')!r} commitTranslation={_gpc.get('translate_commitTranslation')!r}", section="B2")
if BASELINE_ONLY: skip("B2-panel-language-rows")
else: gate("B2-panel-language-rows", (_gp.get("translate_selectedSequence") or "").count(",") >= 5
     and _gp.get("translate_disabledAfterDisableRow") == "true" and _gp.get("translate_enabledAfterEnRow") == "true"
     and _gp.get("translate_closedAfterDone") == "true",
     f"seq={_gp.get('translate_selectedSequence')} disableRow={_gp.get('translate_disabledAfterDisableRow')} enRow={_gp.get('translate_enabledAfterEnRow')} closed={_gp.get('translate_closedAfterDone')}", section="B2")
WORDS10 = {"你好": "hello", "谢谢": "thank you", "朋友": "friend", "今天": "today", "明天": "tomorrow",
           "吃饭": "have a meal", "学习": "study", "工作": "work", "喜欢": "like", "中国": "China"}
for _mode in ("inner", "fold"):
    _g = geo(f"bilingual-10-{_mode}")
    for _w, _en in WORDS10.items():
        if BASELINE_ONLY: skip(f"B2-T6-word-{_w}-{_mode}")
        else: gate(f"B2-T6-word-{_w}-{_mode}",
             _g.get(f"translate_word.{_w}.translation") == _en and _g.get(f"translate_word.{_w}.field") == _en,
             f"translation={_g.get(f'translate_word.{_w}.translation')!r} field={_g.get(f'translate_word.{_w}.field')!r} expected={_en!r}",
             section="B2")
    if BASELINE_ONLY: skip(f"B2-T10-sentence-{_mode}")
    else: gate(f"B2-T10-sentence-{_mode}", _g.get("translate_sentenceField") == "I like China",
         f"sentence={_g.get('translate_sentenceField')!r}", section="B2")
_gr = geo("translate-retry-inner")
if BASELINE_ONLY: skip("B2-T7-retry-after-packmissing")
else: gate("B2-T7-retry-after-packmissing", _gr.get("translate_retrySecondTranslation") == "hello",
     f"first={_gr.get('translate_retryFirstTranslation')!r} second={_gr.get('translate_retrySecondTranslation')!r}", section="B2")
_gs = geo("translate-store-inner")
if BASELINE_ONLY: skip("B2-T8-store-persistence")
else: gate("B2-T8-store-persistence", _gs.get("translate_reloadedAfterFreshStore") == "true" and _gs.get("translate_reloadedAfterCache") == "true",
     f"fresh={_gs.get('translate_reloadedAfterFreshStore')} afterCache={_gs.get('translate_reloadedAfterCache')} shared={_gs.get('translate_sharedEnabled')}", section="B2")
_gpair = geo("translate-pair-inner")
if BASELINE_ONLY: skip("B2-T9-pair-ja")
else: gate("B2-T9-pair-ja", _gpair.get("translate_pairLanguage") == "ja" and bool(_gpair.get("translate_pairTranslation")),
     f"pair={_gpair.get('translate_pairLanguage')} translation={_gpair.get('translate_pairTranslation')!r}", section="B2")

# ---- B3 剪贴板十门 ----
_gc = geo("clipboard-collect-inner")
if BASELINE_ONLY: skip("B3-collect")
else: gate("B3-collect", "收集门禁文本" in (_gc.get("clipboard_entries") or "") and "收集门禁文本" in (_gc.get("clipboard_panelTexts") or ""),
     f"entries={_gc.get('clipboard_entries')!r} panel={_gc.get('clipboard_panelTexts')!r}", section="B3")
_gt = geo("clipboard-tap-insert-inner")
if BASELINE_ONLY: skip("B3-tap-insert")
else: gate("B3-tap-insert", _gt.get("clipboard_field") == "第一条", f"field={_gt.get('clipboard_field')!r}", section="B3")
_gp3 = geo("clipboard-pin-inner")
if BASELINE_ONLY: skip("B3-pin")
else: gate("B3-pin", _gp3.get("clipboard_pinResult") == "true" and "置顶候选" in (_gp3.get("clipboard_pinnedTexts") or ""),
     f"pin={_gp3.get('clipboard_pinResult')} pinned={_gp3.get('clipboard_pinnedTexts')!r}", section="B3")
_gpp = geo("clipboard-pin-persist-inner")
if BASELINE_ONLY: skip("B3-pin-persist")
else: gate("B3-pin-persist", "持久置顶" in (_gpp.get("clipboard_pinnedTexts") or ""),
     f"pinned={_gpp.get('clipboard_pinnedTexts')!r}", section="B3")
_gd3 = geo("clipboard-delete-inner")
if BASELINE_ONLY: skip("B3-delete")
else: gate("B3-delete", _gd3.get("clipboard_swipeHasDelete") == "true" and _gd3.get("clipboard_deleteResult") == "true"
     and "待删条" not in (_gd3.get("clipboard_entriesAfter") or "") and "保留条" in (_gd3.get("clipboard_entriesAfter") or ""),
     f"swipeDelete={_gd3.get('clipboard_swipeHasDelete')} del={_gd3.get('clipboard_deleteResult')} after={_gd3.get('clipboard_entriesAfter')!r}", section="B3")
_gcl = geo("clipboard-clear-inner")
if BASELINE_ONLY: skip("B3-clear")
else: gate("B3-clear", (_gcl.get("clipboard_entriesAfter") or "") == "" and _gcl.get("clipboard_emptyVisible") == "true",
     f"after={_gcl.get('clipboard_entriesAfter')!r} emptyVisible={_gcl.get('clipboard_emptyVisible')}", section="B3")
_gco = geo("clipboard-code-inner")
if BASELINE_ONLY: skip("B3-code")
else: gate("B3-code", _gco.get("clipboard_codeVisible") == "true" and _gco.get("clipboard_codeText") == "123456"
     and "123456" in (_gco.get("clipboard_field") or ""),
     f"visible={_gco.get('clipboard_codeVisible')} code={_gco.get('clipboard_codeText')!r} field={_gco.get('clipboard_field')!r}", section="B3")
_gla = geo("clipboard-layout-inner")
if BASELINE_ONLY: skip("B3-layout")
else: gate("B3-layout", _gla.get("clipboard_planeVisible") == "true" and _gla.get("clipboard_panelAboveKeys") == "true"
     and _gla.get("clipboard_hasAddButton") == "true",
     f"planeVisible={_gla.get('clipboard_planeVisible')} aboveKeys={_gla.get('clipboard_panelAboveKeys')} add={_gla.get('clipboard_hasAddButton')} rowH={_gla.get('clipboard_rowHeights')}", section="B3")
_gad = geo("clipboard-add-inner")
if BASELINE_ONLY: skip("B3-add")
else: gate("B3-add", _gad.get("clipboard_hasAddButton") == "true",
     f"add={_gad.get('clipboard_hasAddButton')} after={_gad.get('clipboard_entriesAfter')!r}", section="B3")

# ---- B4 收起键盘（双态请求发出 + 普查项）----
for _mode in ("inner", "fold"):
    _g = geo(f"kb-hide-keyboard-{_mode}")
    gate(f"B4-hide-keyboard-{_mode}", _g.get("flow_keyboardDismissed") == "true" and _g.get("keyboardDismissed") is True,
         f"before={_g.get('flow_hideRequestsBefore')} after={_g.get('flow_hideRequestsAfter')} dismissed={_g.get('keyboardDismissed')} (真机由宿主执行收起，舞台以请求为据)",
         section="B4")

# ---- B7 展开/折叠形态分别设置 + 反设互不串扰 ----
for _cfg, _fold_t9, _unfold_t9 in (("a", True, False), ("b", False, True)):
    _gf7 = geo(f"kb-foldform-{_cfg}-fold"); _gu7 = geo(f"kb-foldform-{_cfg}-inner")
    if BASELINE_ONLY: skip(f"B7-foldform-{_cfg}")
    else: gate(f"B7-foldform-{_cfg}",
         _gf7.get("t9Active") is _fold_t9 and _gu7.get("t9Active") is _unfold_t9
         and _gf7.get("foldedForm") == ("t9" if _fold_t9 else "full")
         and _gu7.get("unfoldedForm") == ("t9" if _unfold_t9 else "full"),
         f"fold t9={_gf7.get('t9Active')} foldedForm={_gf7.get('foldedForm')} | unfold t9={_gu7.get('t9Active')} unfoldedForm={_gu7.get('unfoldedForm')}",
         section="B7")

# ---- B8 键盘调节：高度（gate4）+ 设置面板逐行生效汇总 ----
for _mode in ("inner", "fold"):
    _g = geo(f"census-kbsettings-{_mode}")
    _items = _g.get("censusItems") or []
    _by_section = {}
    for _it in _items:
        _sec = (_it.get("id") or "").split(".")[1] if len((_it.get("id") or "").split(".")) > 1 else "?"
        _by_section.setdefault(_sec, []).append(_it)
    for _sec in ("toolbar", "keycolor", "translate", "layout", "haptics", "lab", "crossdevice"):
        _rows = _by_section.get(_sec) or []
        _failed = [_it.get("id") for _it in _rows if _it.get("responded") is not True]
        if BASELINE_ONLY: skip(f"B8-kbsettings-{_sec}-{_mode}")
        else: gate(f"B8-kbsettings-{_sec}-{_mode}", len(_rows) >= 1 and not _failed,
             f"rows={len(_rows)} failed={_failed}", section="B8")

# ---- B9 回车发送三态：跟随 returnKeyType 10 态文案 + 行为 ----
RETURN_EXPECT = {"search": ("搜索", True), "go": ("前往", True), "done": ("完成", True),
                 "join": ("加入", True), "route": ("路线", True), "emergency": ("紧急呼叫", True),
                 "next": ("下一步", False), "continue": ("继续", False)}
# 基线回车 10 态：上游 ReturnKeyStyle 符号（returnKeyText 字段承载 symbol）。
if BASELINE_ONLY:
    RETURN_EXPECT = {"search": ("magnifyingglass", True), "go": ("arrow.right", True), "done": ("checkmark", True),
                     "join": ("arrow.right", True), "route": ("arrow.right", True), "emergency": ("phone", True),
                     "next": ("chevron.right", False), "continue": ("chevron.right", False)}
for _rk, (_text, _action) in RETURN_EXPECT.items():
    _g = geo(f"kb-return-{_rk}-inner")
    gate(f"B9-return-{_rk}", _g.get("returnKeyText") == _text and _g.get("returnKeyIsAction") is _action,
         f"text={_g.get('returnKeyText')!r} action={_g.get('returnKeyIsAction')} expected={_text!r}/{_action}", section="B9")
for _mode in ("inner", "fold"):
    _g = geo(f"kb-return-behavior-{_mode}")
    gate(f"B9-return-behavior-{_mode}", (_g.get("flow_returnFieldAfter") or "").startswith("你好") and (_g.get("flow_returnFieldAfter") or "").endswith("\n"),
         f"field={_g.get('flow_returnFieldAfter')!r} (组词空格上屏后回车换行；发送由宿主拦截)", section="B9")

# ---- 键色 2d-2h（A-THEME，期望=上游 KeyboardThemeColors 常量；容差 ≤2/通道）----
THEME_EXPECT = {
    "black": {"key": (0x1C,0x1C,0x1E), "bg": (0x00,0x00,0x00), "action": (0x00,0x7A,0xFF), "held": (0x48,0x48,0x4A)},
    "white": {"key": (0xF1,0xF2,0xF5), "bg": (0xFF,0xFF,0xFF), "action": (0x00,0x7A,0xFF), "held": (0xDE,0xDE,0xDE)},
    "navy": {"key": (0x16,0x26,0x3D), "bg": (0x08,0x0F,0x1C), "action": (0x25,0x63,0xEB), "held": (0x27,0x40,0x5F)},
    "forest": {"key": (0x17,0x31,0x24), "bg": (0x06,0x13,0x0C), "action": (0x1F,0x7A,0x4C), "held": (0x27,0x4E,0x3B)},
    "ember": {"key": (0x33,0x1A,0x14), "bg": (0x18,0x0B,0x07), "action": (0xC2,0x41,0x0C), "held": (0x50,0x2C,0x23)},
    "burgundy": {"key": (0x80,0x00,0x20), "bg": None, "action": (0xC8,0x1E,0x3A), "held": (0xA8,0x26,0x3C)},
    "cocoa": {"key": (0x2D,0x15,0x09), "bg": None, "action": (0xB4,0x53,0x09), "held": (0x53,0x30,0x1B)},
    "inkTeal": {"key": (0x38,0x4A,0x4A), "bg": None, "action": (0x1F,0x76,0x6E), "held": (0x50,0x66,0x66)},
}
def _close(px, target, tol=2):
    return px is not None and target is not None and all(abs(px[i]-target[i]) <= tol for i in range(3))

def _keycolor_parts(shot_name):
    g = geo(shot_name); im = img(f"{shot_name}.png")
    kp = g.get("keyPoints") or {}
    if not im or not kp: return g, {}
    s = scale_for(g, im)
    return g, {part: sample(im, kp[part], s, rad=4) for part in kp}

# 2d 静止逐 part（内屏浅色）+ 2h 双态/深浅期望一致性
for _color, _exp in THEME_EXPECT.items():
    if BASELINE_ONLY and _color in ("burgundy", "cocoa", "inkTeal"):
        skip(f"2d-keycolor-{_color}"); skip(f"2f-keycolor-return-{_color}"); skip(f"2g-keycolor-held-{_color}")
        for _variant in ("fold", "inner-dark", "fold-dark"): skip(f"2h-keycolor-{_color}-{_variant}")
        continue
    _g, _parts = _keycolor_parts(f"keycolor-{_color}-inner")
    _bg_expect = _exp["bg"]
    _bg_ok = True
    if _bg_expect is not None:
        _bg_ok = _close(_parts.get("gap"), _bg_expect) and _close(_parts.get("panel"), _bg_expect) and _close(_parts.get("strip"), _bg_expect)
    gate(f"2d-keycolor-{_color}",
         _close(_parts.get("letter"), _exp["key"]) and _close(_parts.get("function"), _exp["key"])
         and _close(_parts.get("space"), _exp["key"]) and _bg_ok and _g.get("keyColorName") == _color,
         f"parts={_parts} expectKey={_exp['key']} expectBg={_bg_expect} name={_g.get('keyColorName')}",
         section="A-THEME-01")
    _gr2, _rparts = _keycolor_parts(f"keycolor-{_color}-return-inner")
    gate(f"2f-keycolor-return-{_color}", _close(_rparts.get("return"), _exp["action"]),
         f"returnPx={_rparts.get('return')} expectAction={_exp['action']}", section="A-THEME-01")
    _gh, _hparts = _keycolor_parts(f"keycolor-{_color}-held-inner")
    gate(f"2g-keycolor-held-{_color}", _close(_hparts.get("letter"), _exp["held"], tol=3),
         f"heldPx={_hparts.get('letter')} expectHeld={_exp['held']}", section="A-THEME-01")
    for _variant in ("fold", "inner-dark", "fold-dark"):
        _gv, _vparts = _keycolor_parts(f"keycolor-{_color}-{_variant}")
        gate(f"2h-keycolor-{_color}-{_variant}",
             _close(_vparts.get("letter"), _exp["key"]) and _gv.get("keyColorName") == _color,
             f"letterPx={_vparts.get('letter')} expectKey={_exp['key']} appearance={_gv.get('appearance')}",
             section="A-THEME-01")
# 2e 双跑比对：upstream 基线截图缺失时单门 FAIL 明说（基线跑在 upstream 树产出后启用比对）
_upstream_dir = os.path.join(SHOTS, "upstream")
if BASELINE_ONLY:
    skip("2e-keycolor-upstream-diff", "skip-reference: baseline run is the upstream reference itself", section="A-THEME-01")
else: gate("2e-keycolor-upstream-diff", os.path.isdir(_upstream_dir),
     "upstream baseline shots absent in this run; 2d absolute expectations carry the verdict (run upstream tree baseline to enable 2e pixel diff)",
     section="A-THEME-01")

# ---- 真机人工项（模拟器不可验，不计 pass/fail，逐项列出）----
MANUAL_ITEMS = [
    ("A-APP-14", "Live Activity/Dynamic Island 活动出现与 Stop/Cancel"),
    ("A-APP-15", "Control Widget 控制中心启停听写"),
    ("A-APP-16", "App Intents/Shortcuts 执行"),
    ("A-DICT-17", "听写修正学习闭环（改上屏文→再听写应用）"),
    ("A-DICT-01..05", "四引擎听写路由（Apple/Parakeet/ZhASR/Ultra）真机路由断言"),
    ("A-DICT-24", "听写中断恢复"),
    ("A-PLAT-05/06", "iPad docked/floating 逐键（需 iPad 模拟器/真机）"),
]
print("MANUAL (device-only, not counted):")
for _id, _desc in MANUAL_ITEMS:
    print(f"MANUAL {_id}: {_desc}")

_counted = [r for r in results if not r.get("skip")]
out = {"allPass": all(r["pass"] for r in _counted), "results": results,
       "baselineOnly": BASELINE_ONLY,
       "counts": {"pass": sum(1 for r in _counted if r["pass"]),
                  "fail": sum(1 for r in _counted if not r["pass"]),
                  "skip": len(results) - len(_counted)}}
json.dump(out, open(os.path.join(SHOTS, "gates-eval.json"), "w"), ensure_ascii=False, indent=2)
print(f"counts pass={out['counts']['pass']} fail={out['counts']['fail']} skip={out['counts']['skip']}")
print("ALLPASS" if out["allPass"] else "SOME-FAIL")
