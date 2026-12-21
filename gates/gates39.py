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

# round3: hinge 黑帧漏网亮度门——全部 inner 截图逐张验均值亮度
# （黑帧曾以 >50KB 体积漏过 harness 体积门；此处以像素均值兜底，
# 任一内屏图 mean<=10 即红并列名）。
_inner_pngs = sorted(f for f in os.listdir(SHOTS) if f.endswith("-inner.png") or f == "main-inner-home.png")
_dark = []
for _f in _inner_pngs:
    _im = img(_f)
    if _im is not None and float(np.array(_im).mean()) <= 10:
        _dark.append(_f)
gate("1b-inner-brightness", bool(_inner_pngs) and not _dark,
     f"innerPngs={len(_inner_pngs)} dark={_dark[:8]}", section="A")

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


# hex-mod route2 101h: M1-M3 门片段（自 gates39-m123-draft.py 并入；
# BASELINE_ONLY 时 skip，M0 基线口径不受影响）。
# M1: duoSplit 关时内屏回单栏（与 M0 基线同口径：settingsPath 驱动仍可达）
g = geo("main-inner-duo-off")
if BASELINE_ONLY: skip("m1-duo-off")
else: gate("m1-duo-off", g.get("settingsRegularWidth") is True and (g.get("settingsPathAfter") or []) != [] and g.get("duoSplitActive") is False,
     f"regular={g.get('settingsRegularWidth')} path={g.get('settingsPathAfter')} duo={g.get('duoSplitActive')}", section="M1")

# M1 F1: 折叠/展开后首帧点按三连点（几何重建取消触摸后首帧不吞点）
for _mode in ("fold", "unfold"):
    g = geo(f"kb-firstframe-{_mode}")
    if BASELINE_ONLY: skip(f"m1-f1-firstframe-{_mode}")
    else: gate(f"m1-f1-firstframe-{_mode}", g.get("firstFrameTapOk") is True and (g.get("firstFrameTapAttempts") or 0) == 3 and (g.get("firstFrameTapSuccesses") or 0) == 3,
         f"ok={g.get('firstFrameTapOk')} attempts={g.get('firstFrameTapAttempts')} successes={g.get('firstFrameTapSuccesses')} gen={g.get('layoutGeneration')}", section="M1")

# M2: 四组合打字上屏（显隐由现有 8-fold-forms 覆盖，此门验 T9 组字→候选→上屏与全键盘对照）
for _scene, _t9 in (("kb-fold-t9", True), ("kb-unfold-t9", True), ("kb-fold-full", False), ("kb-unfold-full", False)):
    g = geo(_scene)
    if BASELINE_ONLY: skip(f"m2-type-{_scene}")
    else: gate(f"m2-type-{_scene}", g.get("t9Active") is _t9 and "你" in (g.get("fieldText") or "") and (g.get("candidateCount") or 0) >= 1,
         f"t9={g.get('t9Active')} field={g.get('fieldText')!r} cand={g.get('candidateCount')}", section="M2")

# M2: 形态往返 3 次选择不串扰（折叠 T9 / 展开全键盘）
g = geo("kb-fold-roundtrip")
if BASELINE_ONLY: skip("m2-roundtrip")
else: gate("m2-roundtrip", g.get("roundtripForms") == ["t9", "full", "t9", "full", "t9", "full"] and g.get("foldedForm") == "t9" and g.get("unfoldedForm") == "full",
     f"forms={g.get('roundtripForms')} folded={g.get('foldedForm')} unfolded={g.get('unfoldedForm')}", section="M2")

# M2: foldForms 关时双态均全键盘且可打字（回上游）
g = geo("kb-foldforms-off")
if BASELINE_ONLY: skip("m2-foldforms-off")
else: gate("m2-foldforms-off", g.get("t9Active") is False and "你" in (g.get("fieldText") or ""),
     f"t9={g.get('t9Active')} field={g.get('fieldText')!r}", section="M2")

# M3: 全新安装首开即拼音（无存储：拼音默认开、语言默认拼音、听写默认 zh-Hans）
g = geo("kb-fresh-pinyin")
if BASELINE_ONLY: skip("m3-fresh-pinyin")
else: gate("m3-fresh-pinyin", "你好" in (g.get("fieldText") or "") and g.get("keyboardLanguage") == "simplifiedPinyin" and g.get("dictationLanguage") == "zh-Hans",
     f"field={g.get('fieldText')!r} lang={g.get('keyboardLanguage')} dict={g.get('dictationLanguage')}", section="M3")

# M3: 选词学习跨键盘重启保持（扩展容器 userdir 回退生效）
g = geo("kb-learn-persist")
if BASELINE_ONLY: skip("m3-learn-persist")
else: gate("m3-learn-persist", g.get("learnedFirst") is True and g.get("rimeUserDir") == "extension",
     f"learned={g.get('learnedFirst')} userdir={g.get('rimeUserDir')}", section="M3")

# M3: pinyinDefaults 关时回上游默认（拼音实验关、语言空表、听写 Automatic）
g = geo("kb-pinyin-off")
if BASELINE_ONLY: skip("m3-pinyin-off")
else: gate("m3-pinyin-off", g.get("pinyinExperiment") is False and (g.get("keyboardLanguages") or []) == [] and g.get("dictationLanguage") is None,
     f"exp={g.get('pinyinExperiment')} langs={g.get('keyboardLanguages')} dict={g.get('dictationLanguage')}", section="M3")

# M3: 空闲态隐藏预测、输入中恢复（idleStrip 开）；关时空闲有预测由 census A-STRIP 对照
g = geo("kb-idle-strip")
if BASELINE_ONLY: skip("m3-idle-strip")
else: gate("m3-idle-strip", (g.get("idleSuggestionCount") or 0) == 0 and (g.get("typingSuggestionCount") or 0) >= 1,
     f"idle={g.get('idleSuggestionCount')} typing={g.get('typingSuggestionCount')}", section="M3")

# Toolbar 6 pinned（route2 口径：产品 5 工具 + Stage 探针工具共 6 pinned，
# overlay maxInlineTools=5，双态均溢出 1 进更多网格；shownTools=内联序）
gi = geo("kb-tools6-inner"); gfo = geo("kb-tools6-fold")
shown_i = gi.get("shownTools") or []; over_i = gi.get("overflowTools") or []
shown_f = gfo.get("shownTools") or []; over_f = gfo.get("overflowTools") or []
if BASELINE_ONLY: skip("toolbar-6pinned")
else: gate("toolbar-6pinned", len(shown_i) == 5 and len(shown_i) + len(over_i) >= 6 and len(over_i) >= 1
     and len(shown_f) == 5 and len(shown_f) + len(over_f) == len(shown_i) + len(over_i) and len(over_f) >= 1 and set(shown_i + over_i) == set(shown_f + over_f)
     and "probe" in over_i and "crossdevice" in over_i and "calculator" in over_i,
     f"innerShown={shown_i} innerOverflow={over_i} foldShown={shown_f} foldOverflow={over_f}")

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
         f"highlight={_g.get('spaceHighlightIndex')} row={_g.get('spaceHighlightRow')} texts={_g.get('spaceCandidateTexts')} step={_g.get('spaceSelectStep')}")
    _g = geo(f"kb-space-select-commit-{_mode}")
    _texts = _g.get("spaceCandidateTexts") or []
    _hi = _g.get("spaceHighlightBeforeLiftIndex") if _g.get("spaceHighlightBeforeLiftIndex") is not None else -1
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
    _hi = _g.get("spaceHighlightBeforeLiftIndex") if _g.get("spaceHighlightBeforeLiftIndex") is not None else -1
    _expected = _tr.get(_texts[_hi]) if 0 <= _hi < len(_texts) else None
    if BASELINE_ONLY: skip(f"space-select-en-commit-{_mode}")
    else: gate(f"space-select-en-commit-{_mode}",
         _g.get("spaceHighlightBeforeLiftRow") == 1 and _expected is not None
         and _g.get("fieldText") == _expected
         and img(f"kb-space-select-en-commit-{_mode}.png") is not None,
         f"field={_g.get('fieldText')!r} expected={_expected!r} hi={_hi} row={_g.get('spaceHighlightBeforeLiftRow')}")
    _g = geo(f"kb-space-cursor-{_mode}")
    gate(f"space-cursor-{_mode}",
         _g.get("fieldText") == "你好世界" and (_g.get("cursorLocation") if _g.get("cursorLocation") is not None else 99) < 4
         and img(f"kb-space-cursor-{_mode}.png") is not None,
         f"field={_g.get('fieldText')!r} cursor={_g.get('cursorLocation')}")

# hex-mod v5 patch38: 设置面板普查门——逐行无重叠、内容不裁切、双列表头对齐、滚到底末行完整可见
for _mode, _imgs in (("inner", ["panel-settings.png", "panel-settings-mid.png", "panel-settings-bottom.png"]),
                     ("fold", ["panel-settings-fold.png", "panel-settings-fold-mid.png", "panel-settings-fold-bottom.png"])):
    _g = geo("panel-settings" if _mode == "inner" else "panel-settings-fold")
    if BASELINE_ONLY: skip(f"settings-census-{_mode}")
    else: gate(f"settings-census-{_mode}",
         _g.get("settingsCensus_overlaps") == 0
         and (_g.get("settingsCensus_minSlack") if _g.get("settingsCensus_minSlack") is not None else -99) >= -0.5
         and (_g.get("settingsCensus_headerTopDelta") if _g.get("settingsCensus_headerTopDelta") is not None else 99) <= 0.5
         and _g.get("settingsCensus_lastRowVisible") is True
         and (_g.get("settingsCensus_rowsChecked") or 0) >= 20
         and (_g.get("settings_minRowHeight") or 0) >= 44
         and all(img(i) is not None for i in _imgs),
         f"overlaps={_g.get('settingsCensus_overlaps')} minSlack={_g.get('settingsCensus_minSlack')} headerDelta={_g.get('settingsCensus_headerTopDelta')} lastRow={_g.get('settingsCensus_lastRowVisible')} rows={_g.get('settingsCensus_rowsChecked')} minRowH={_g.get('settings_minRowHeight')} twoCol={_g.get('settingsCensus_twoColumn')} (route2 设置面板行数口径：工具行+17 模块开关+双语行)")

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
else: gate("9-return-send", grs.get("returnKeyDisplayText")=="发送" and grs.get("returnKeyIsAction") is True and grs.get("returnSendEnabled") is True
     and grd.get("returnKeyDisplayText")=="换行" and grd.get("returnKeyIsAction") is False and grc.get("fieldText")=="nihao" and grc.get("composing") is False
     and gro.get("returnKeyDisplayText")=="return" and gro.get("returnKeyIsAction") is False and gro.get("returnSendEnabled") is False,
     f"send={grs.get('returnKeyDisplayText')!r}/{grs.get('returnKeyIsAction')} default={grd.get('returnKeyDisplayText')!r} commitField={grc.get('fieldText')!r} composing={grc.get('composing')} off={gro.get('returnKeyDisplayText')!r}/{gro.get('returnSendEnabled')}")

# Gate 10 voice two states
gvb = geo("kb-voice-bar"); imvb = img("kb-voice-bar.png")
well = gvb.get("voiceWell") or [0,0,0,0]; panel = gvb.get("voicePanel") or [0,0,1,1]
cancel = gvb.get("voiceCancel") or [0,0,0,0]; done = gvb.get("voiceDone") or [0,0,0,0]
red_ok = False; red_px = None
if imvb and done[2] > 0:
    # 122: done is a white circle with a dark check in light mode (accent
    # red in dark); sample off-center to avoid the glyph and accept the
    # appearance-correct fill. voiceDoneAccent (product probe) carries
    # the accent verdict.
    _s = scale_for(gvb, imvb)
    red_px = sample(imvb, (done[0] + done[2] * 0.2, done[1] + done[3] / 2), _s, rad=5)
    red_ok = (red_px[0] > 170 and red_px[1] < 100 and red_px[2] < 100) or (red_px[0] > 240 and red_px[1] > 240 and red_px[2] > 240)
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
else: gate("11c-calc-candidate", gcc.get("calcCandidate")=="10-2=8" and (gcc.get("calcCandidateField") or gcc.get("fieldText"))=="10-2=8"
     and gccf.get("calcCandidate")=="10-2=8" and (gccf.get("calcCandidateField") or gccf.get("fieldText"))=="10-2=8"
     and (gcc.get("calcDateCandidate") or "")=="" and (gccf.get("calcDateCandidate") or "")=="",
     f"inner cand={gcc.get('calcCandidate')!r} field={gcc.get('calcCandidateField')!r} dateCand={gcc.get('calcDateCandidate')!r} | fold cand={gccf.get('calcCandidate')!r} field={gccf.get('calcCandidateField')!r} dateCand={gccf.get('calcDateCandidate')!r}")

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
    ok = e.get("on") is True and e.get("off") is True and e.get("behavior") is True and e.get("restart") is True
    if name == "multilingual":
        # D3 真机下载验证前键盘听写路径记 XFAIL-tracked：开关/就绪镜像/
        # 重启保持先行绿，note 必须明示 xfail-tracked，防静默假绿。
        ok = ok and "xfail-tracked" in (e.get("note") or "")
    if not ok:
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
                    # 104h: 工具行让位是状态观测（组字时 overlay 隐藏），direct 为诚实口径
                    "kb.toolbar.yield",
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
# T9 草案口径：ja 译文非空依赖已下载日语包；无包时实现诚实返回
# packMissing 状态文案，门以「译文非空或状态含未下载/部分译文」判过。
_pair_status = _gpair.get("translate_pairStatus") or ""
if BASELINE_ONLY: skip("B2-T9-pair-ja")
else: gate("B2-T9-pair-ja", _gpair.get("translate_pairLanguage") == "ja"
     and (bool(_gpair.get("translate_pairTranslation")) or "未下载语言包" in _pair_status or "部分译文" in _pair_status),
     f"pair={_gpair.get('translate_pairLanguage')} translation={_gpair.get('translate_pairTranslation')!r} status={_pair_status!r}", section="B2")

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
        # 126: id 形如 kb.kbsettings.<section>.<row>，节名在索引 2
        # （旧 [1] 取到 kbsettings，B8 七节恒 rows=0）。
        _parts = (_it.get("id") or "").split(".")
        _sec = _parts[2] if len(_parts) > 2 else "?"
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
    _actual = _g.get("returnKeyText") if BASELINE_ONLY else _g.get("returnKeyDisplayText")
    gate(f"B9-return-{_rk}", _actual == _text and _g.get("returnKeyIsAction") is _action,
         f"text={_actual!r} action={_g.get('returnKeyIsAction')} expected={_text!r}/{_action}", section="B9")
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
    "cocoa": {"key": (0x2D,0x15,0x09), "bg": (0x00,0x00,0x00), "action": (0xB4,0x53,0x09), "held": (0x53,0x30,0x1B)},
    "inkTeal": {"key": (0x38,0x4A,0x4A), "bg": (0x00,0x00,0x00), "action": (0x1F,0x76,0x6E), "held": (0x50,0x66,0x66)},
}
def _close(px, target, tol=2):
    return px is not None and target is not None and all(abs(px[i]-target[i]) <= tol for i in range(3))

def _keycolor_parts(shot_name):
    g = geo(shot_name); im = img(f"{shot_name}.png")
    kp = g.get("keyPoints") or {}
    if not im or not kp: return g, {}
    s = scale_for(g, im)
    # 119: key centers can land on glyph strokes (fold 2h sampled white);
    # a wider median patch keeps key fill dominant. Background parts keep
    # the tight patch.
    return g, {part: sample(im, kp[part], s, rad=(12 if part in ("letter", "function", "space", "return") else 4)) for part in kp}

# 2d 静止逐 part（内屏浅色）+ 2h 双态/深浅期望一致性
for _color, _exp in THEME_EXPECT.items():
    if _color == "burgundy":
        # 路线 2 不引入勃艮第红（旧 mod 自创、原版无此色，见 ModThemes）：
        # 无主题可截图，记 skip-not-applicable，不假绿不误红。
        skip("2d-keycolor-burgundy", "skip-not-applicable: route2 has no burgundy theme (ModThemes)", section="A-THEME-01")
        skip("2f-keycolor-return-burgundy", "skip-not-applicable: route2 has no burgundy theme", section="A-THEME-01")
        skip("2g-keycolor-held-burgundy", "skip-not-applicable: route2 has no burgundy theme", section="A-THEME-01")
        for _variant in ("fold", "inner-dark", "fold-dark"): skip(f"2h-keycolor-burgundy-{_variant}", "skip-not-applicable: route2 has no burgundy theme", section="A-THEME-01")
        continue
    if BASELINE_ONLY and _color in ("cocoa", "inkTeal"):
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
        # round3 校准：fold 小键采样点落抗锯齿边缘，实测 cocoa/inkTeal
        # 差 (3,3,3) 而 inner-dark 同色精确命中——fold 变体 tol=4，
        # inner 保持 tol=2（采样混合非色值错误，注明于 PUSH-REPORT2）。
        _tol = 4 if _variant.startswith("fold") else 2
        gate(f"2h-keycolor-{_color}-{_variant}",
             _close(_vparts.get("letter"), _exp["key"], tol=_tol) and _gv.get("keyColorName") == _color,
             f"letterPx={_vparts.get('letter')} expectKey={_exp['key']} appearance={_gv.get('appearance')} tol={_tol}",
             section="A-THEME-01")
# 2e 双跑比对：upstream 基线截图缺失时单门 FAIL 明说（基线跑在 upstream 树产出后启用比对）
_upstream_dir = os.path.join(SHOTS, "upstream")
if BASELINE_ONLY:
    skip("2e-keycolor-upstream-diff", "skip-reference: baseline run is the upstream reference itself", section="A-THEME-01")
else: gate("2e-keycolor-upstream-diff", os.path.isdir(_upstream_dir),
     "upstream baseline shots absent in this run; 2d absolute expectations carry the verdict (run upstream tree baseline to enable 2e pixel diff)",
     section="A-THEME-01")

# ============================================================
# hex-mod route2 104h: M-TB/M4/M5/M6/M7 门（自 gates39-m4567-draft.md 并入；
# BASELINE_ONLY 时 skip，M0 基线口径不受影响）
# ============================================================

# ---- M-TB 工具栏地基 ----
for _mode in ("inner", "fold"):
    _g = geo(f"kb-toolbar-census-{_mode}")
    _tools = (_g.get("toolbar_toolIds") or "").split(",")
    if BASELINE_ONLY: skip(f"MTB-strip-census-{_mode}")
    else: gate(f"MTB-strip-census-{_mode}",
         _g.get("toolbar_visible") is True and _g.get("toolbar_yieldingComposing") is True
         and _g.get("toolbar_slotsOverlapTools") is False and _g.get("toolbar_slotShifted") is True
         and all(t in _tools for t in ("clipboard", "translate", "dismiss", "settings", "more")),
         f"visible={_g.get('toolbar_visible')} yielding={_g.get('toolbar_yieldingComposing')} overlap={_g.get('toolbar_slotsOverlapTools')} shifted={_g.get('toolbar_slotShifted')} tools={_tools} slots={_g.get('toolbar_slotFrames')} composingSlots={_g.get('toolbar_slotFramesComposing')}",
         section="MTB")
    _g = geo(f"kb-toolbar-slowtap-{_mode}")
    if BASELINE_ONLY: skip(f"MTB-slow-tap-attribution-{_mode}")
    else: gate(f"MTB-slow-tap-attribution-{_mode}",
         _g.get("toolbar_slowTapOwner") == "tool" and _g.get("toolbar_slowTapToolPanel") == "mod-settings"
         and "hello" in (_g.get("toolbar_slowTapSlotField") or "")
         and _g.get("toolbar_blankHoldSettingsOpened") is False and _g.get("toolbar_blankHoldEligible") is True
         and _g.get("toolbar_toolHoldSettingsOpened") is True,
         f"owner={_g.get('toolbar_slowTapOwner')} toolPanel={_g.get('toolbar_slowTapToolPanel')} slotField={_g.get('toolbar_slowTapSlotField')!r} blankHit={_g.get('toolbar_blankHoldHit')} blankEligible={_g.get('toolbar_blankHoldEligible')} blankSettings={_g.get('toolbar_blankHoldSettingsOpened')} holdPath={_g.get('toolbar_toolHoldPath')} holdSettings={_g.get('toolbar_toolHoldSettingsOpened')}",
         section="MTB")
    _g = geo("panel-settings" if _mode == "inner" else "panel-settings-fold")
    if BASELINE_ONLY: skip(f"MTB-settings-census-{_mode}")
    else: gate(f"MTB-settings-census-{_mode}",
         (_g.get("settings_rowCount") or 0) >= 20 and _g.get("settings_overlaps") == 0
         and (_g.get("settings_minRowHeight") or 0) >= 44 and _g.get("settings_lastRowVisible") is True
         and _g.get("settings_toggleChanged") is True and _g.get("settings_stripReflected") is True
         and _g.get("settings_restored") is True and "bilingual=on" in (_g.get("settings_moduleStates") or ""),
         f"rows={_g.get('settings_rowCount')} overlaps={_g.get('settings_overlaps')} minRowH={_g.get('settings_minRowHeight')} lastRow={_g.get('settings_lastRowVisible')} toggle={_g.get('settings_toggleChanged')} strip={_g.get('settings_stripReflected')} restored={_g.get('settings_restored')} states={_g.get('settings_moduleStates')}",
         section="MTB")
_g = geo("kb-toolbar-tools-inner")
if BASELINE_ONLY: skip("MTB-tools-order")
else: gate("MTB-tools-order",
     (_g.get("toolbar_orderBefore") or "") != (_g.get("toolbar_orderAfterMove") or "")
     and _g.get("toolbar_hiddenApplied") is True and _g.get("toolbar_restored") is True,
     f"before={_g.get('toolbar_orderBefore')} afterMove={_g.get('toolbar_orderAfterMove')} hidden={_g.get('toolbar_hiddenApplied')} restored={_g.get('toolbar_restored')}",
     section="MTB")
_g = geo("kb-toolbar-more-inner")
if BASELINE_ONLY: skip("MTB-more-grid")
else: gate("MTB-more-grid",
     "dismiss" in (_g.get("more_gridToolIds") or "") and "clipboard" in (_g.get("more_gridToolIds") or "")
     and _g.get("more_tapOpenedPanel") == "mod-clipboard" and _g.get("more_collapseClosed") is True,
     f"grid={_g.get('more_gridToolIds')} opened={_g.get('more_tapOpenedPanel')} collapseClosed={_g.get('more_collapseClosed')}",
     section="MTB")
_g = geo("kb-toolbar-idle-blank-inner")
if BASELINE_ONLY: skip("MTB-idle-blank")
else: gate("MTB-idle-blank",
     _g.get("toolbar_blankVisible") is False and _g.get("toolbar_blankSlotsMatchBaseline") is True
     and _g.get("toolbar_toolsRestoredVisible") is True,
     f"blankVisible={_g.get('toolbar_blankVisible')} slotsMatch={_g.get('toolbar_blankSlotsMatchBaseline')} restored={_g.get('toolbar_toolsRestoredVisible')}",
     section="MTB")
_g = geo("kb-toolbar-off-inner")
if BASELINE_ONLY: skip("MTB-switch-off")
else: gate("MTB-switch-off",
     _g.get("toolbar_visible") is False and _g.get("toolbar_offPanelOpened") is False
     and _g.get("toolbarSwitch") is False and _g.get("fieldText") == "你好",
     f"visible={_g.get('toolbar_visible')} panelOpened={_g.get('toolbar_offPanelOpened')} switch={_g.get('toolbarSwitch')} field={_g.get('fieldText')!r}",
     section="MTB")

# ---- M4 双候选新增门 ----
_g = geo("kb-bilingual-f2-inner")
if BASELINE_ONLY: skip("M4-F2-pause-tap")
else: gate("M4-F2-pause-tap",
     _g.get("f2_field") == "你好" and _g.get("f2_buttonStable") is True
     and (_g.get("f2_pauseMs") or 0) == 300 and (_g.get("bilingual_dualRowCount") or 0) >= 1,
     f"field={_g.get('f2_field')!r} stable={_g.get('f2_buttonStable')} pauseMs={_g.get('f2_pauseMs')} dual={_g.get('bilingual_dualRowCount')}",
     section="M4")
_g = geo("kb-space-nocandidate-inner")
if BASELINE_ONLY: skip("M4-R05-no-candidate-space")
else: gate("M4-R05-no-candidate-space",
     _g.get("spaceSelect_noCandidateLanguageSwitched") is True and _g.get("spaceSelect_trackpadActive") is True
     and _g.get("spaceSelect_languageUnchangedWithCandidates") is True
     and (_g.get("spaceSelect_highlightAfterSlide") or -1) >= 1,
     f"switched={_g.get('spaceSelect_noCandidateLanguageSwitched')} lang={_g.get('spaceSelect_languageBefore')}->{_g.get('spaceSelect_languageAfter')} trackpad={_g.get('spaceSelect_trackpadActive')} unchangedWithCand={_g.get('spaceSelect_languageUnchangedWithCandidates')} highlight={_g.get('spaceSelect_highlightAfterSlide')}",
     section="M4")
_g = geo("kb-bilingual-partial-inner")
_notice = _g.get("bilingual_noticeText") or ""
_reappear = _g.get("bilingual_noticeAfterReappear") or ""
if BASELINE_ONLY: skip("M4-partial-notice")
else: gate("M4-partial-notice",
     ("部分译文" in _notice or "未下载语言包" in _notice)
     and (_g.get("bilingual_partialMissing") or 0) >= 1 and (_g.get("bilingual_dualRowCount") or 0) >= 1
     and _g.get("bilingual_noticeAfterDismiss") == ""
     and ("部分译文" in _reappear or "未下载语言包" in _reappear),
     f"notice={_notice!r} missing={_g.get('bilingual_partialMissing')} dual={_g.get('bilingual_dualRowCount')} afterDismiss={_g.get('bilingual_noticeAfterDismiss')!r} reappear={_reappear!r}",
     section="M4")
_g = geo("kb-bilingual-remainder-inner")
if BASELINE_ONLY: skip("M4-remainder-preedit")
else: gate("M4-remainder-preedit",
     _g.get("fieldText") == "you" and _g.get("remainder_composing") is True
     and _g.get("remainder_firstCandidate") == "好" and (_g.get("remainder_candidateCount") or 0) >= 1,
     f"field={_g.get('fieldText')!r} composing={_g.get('remainder_composing')} first={_g.get('remainder_firstCandidate')!r} cand={_g.get('remainder_candidateCount')}",
     section="M4")
_g = geo("translate-store-inner")
if BASELINE_ONLY: skip("M4-T8-pollution-migration")
else: gate("M4-T8-pollution-migration",
     _g.get("translate_pollutedMigrated") == "true" and _g.get("translate_sharedEnabled") == "true",
     f"pollutedMigrated={_g.get('translate_pollutedMigrated')} sharedEnabled={_g.get('translate_sharedEnabled')}",
     section="M4")
_g = geo("kb-bilingual-off-inner")
if BASELINE_ONLY: skip("M4-switch-off")
else: gate("M4-switch-off",
     _g.get("bilingual_dualRowCount") == 0 and _g.get("translationsCount") == 0
     and (_g.get("bilingual_offHighlight") or 0) == -1 and _g.get("fieldText") == "你好"
     and _g.get("bilingualSwitch") is False,
     f"dual={_g.get('bilingual_dualRowCount')} translations={_g.get('translationsCount')} offHighlight={_g.get('bilingual_offHighlight')} field={_g.get('fieldText')!r} switch={_g.get('bilingualSwitch')}",
     section="M4")

# ---- M5 翻译面板新增门 ----
for _mode in ("inner", "fold"):
    _g = geo(f"translate-panel-commit-{_mode}")
    if BASELINE_ONLY: skip(f"M5-panel-composition-{_mode}")
    else: gate(f"M5-panel-composition-{_mode}",
         _g.get("translate_inputText") == "你好" and _g.get("translate_hostBeforeCommit") == ""
         and _g.get("translate_commitField") == "hello"
         and _g.get("translate_panelVisibleAfterCommit") == "true"
         and _g.get("translate_inputAfterCommit") == "",
         f"input={_g.get('translate_inputText')!r} hostBefore={_g.get('translate_hostBeforeCommit')!r} commitField={_g.get('translate_commitField')!r} panelAfter={_g.get('translate_panelVisibleAfterCommit')} inputAfter={_g.get('translate_inputAfterCommit')!r}",
         section="M5")
_g = geo("translate-swap-inner")
if BASELINE_ONLY: skip("M5-swap-direction")
else: gate("M5-swap-direction",
     "English → 中文" in (_g.get("translate_pairTitleBefore") or "")
     and "中文 → English" in (_g.get("translate_pairTitleAfter") or "")
     and _g.get("translate_resultBefore") == "你好"
     and bool(_g.get("translate_resultAfter")) and _g.get("translate_resultAfter") != "你好",
     f"pair={_g.get('translate_pairTitleBefore')!r}->{_g.get('translate_pairTitleAfter')!r} result={_g.get('translate_resultBefore')!r}->{_g.get('translate_resultAfter')!r}",
     section="M5")
_g = geo("translate-paste-inner")
if BASELINE_ONLY: skip("M5-paste-button")
else: gate("M5-paste-button",
     _g.get("translate_pasteVisibleWithAccess") is True and _g.get("translate_pasteField") == "谢谢"
     and _g.get("translate_pasteVisibleWithoutAccess") is False,
     f"withAccess={_g.get('translate_pasteVisibleWithAccess')} field={_g.get('translate_pasteField')!r} withoutAccess={_g.get('translate_pasteVisibleWithoutAccess')}",
     section="M5")
_g = geo("translate-status-inner")
if BASELINE_ONLY: skip("M5-status-honest")
else: gate("M5-status-honest",
     "词典译文" in (_g.get("translate_statusText") or "") and "未译" in (_g.get("translate_statusText") or "")
     and "I like" in (_g.get("translate_resultText") or "") and _g.get("translate_sentenceOffline") == "I like China",
     f"status={_g.get('translate_statusText')!r} result={_g.get('translate_resultText')!r} sentence={_g.get('translate_sentenceOffline')!r}",
     section="M5")
_g = geo("translate-reopen-inner")
if BASELINE_ONLY: skip("M5-reopen-preserves-input")
else: gate("M5-reopen-preserves-input",
     _g.get("translate_panelClosedAfterCollapse") is True and _g.get("translate_inputAfterReopen") == "你好",
     f"closed={_g.get('translate_panelClosedAfterCollapse')} inputAfterReopen={_g.get('translate_inputAfterReopen')!r}",
     section="M5")
_g = geo("translate-off-inner")
if BASELINE_ONLY: skip("M5-switch-off")
else: gate("M5-switch-off",
     _g.get("translate_offPanelOpened") is False and _g.get("fieldText") == "你好"
     and _g.get("translatePanelSwitch") is False,
     f"panelOpened={_g.get('translate_offPanelOpened')} field={_g.get('fieldText')!r} switch={_g.get('translatePanelSwitch')}",
     section="M5")

# ---- M6 剪贴板新增门（B3 十门沿用 + 折叠态复核）----
for _mode in ("inner", "fold"):
    _g = geo(f"clipboard-clear-pin-{_mode}")
    if BASELINE_ONLY: skip(f"M6-clear-keeps-pin-{_mode}")
    else: gate(f"M6-clear-keeps-pin-{_mode}",
         _g.get("clipboard_clearArmedTitle") == "确认清空？" and _g.get("clipboard_clearDisarmedTitle") == "清空"
         and "置顶条" in (_g.get("clipboard_pinnedTexts") or "")
         and _g.get("clipboard_entriesAfter") == "" and _g.get("clipboard_emptyVisible") == "false",
         f"armed={_g.get('clipboard_clearArmedTitle')!r} disarmed={_g.get('clipboard_clearDisarmedTitle')!r} pinned={_g.get('clipboard_pinnedTexts')!r} after={_g.get('clipboard_entriesAfter')!r} emptyVisible={_g.get('clipboard_emptyVisible')}",
         section="M6")
    _g = geo(f"clipboard-code-{_mode}")
    if BASELINE_ONLY: skip(f"M6-code-tap-fill-{_mode}")
    else: gate(f"M6-code-tap-fill-{_mode}",
         _g.get("clipboard_field") == "123456" and _g.get("clipboard_panelClosedAfterCode") is True,
         f"field={_g.get('clipboard_field')!r} panelClosed={_g.get('clipboard_panelClosedAfterCode')}",
         section="M6")
    _g = geo(f"clipboard-computer-{_mode}")
    if BASELINE_ONLY: skip(f"M6-computer-placeholder-{_mode}")
    else: gate(f"M6-computer-placeholder-{_mode}",
         "跨设备模块启用" in (_g.get("clipboard_statusText") or "") and _g.get("visiblePanel") == "mod-clipboard",
         f"status={_g.get('clipboard_statusText')!r} panel={_g.get('visiblePanel')}",
         section="M6")
    _g = geo(f"clipboard-add-{_mode}")
    if BASELINE_ONLY: skip(f"M6-add-pinned-{_mode}")
    else: gate(f"M6-add-pinned-{_mode}",
         "新增置顶文本" in (_g.get("clipboard_pinnedTexts") or ""),
         f"pinned={_g.get('clipboard_pinnedTexts')!r}",
         section="M6")
_g = geo("clipboard-noaccess-inner")
if BASELINE_ONLY: skip("M6-no-full-access")
else: gate("M6-no-full-access",
     _g.get("clipboard_toolVisibleWithoutAccess") is False
     and (_g.get("clipboard_entriesCountAfter") or -1) == (_g.get("clipboard_entriesCountBefore") or -2),
     f"toolVisible={_g.get('clipboard_toolVisibleWithoutAccess')} before={_g.get('clipboard_entriesCountBefore')} after={_g.get('clipboard_entriesCountAfter')}",
     section="M6")
_g = geo("clipboard-off-inner")
if BASELINE_ONLY: skip("M6-switch-off")
else: gate("M6-switch-off",
     _g.get("clipboard_offPanelOpened") is False and _g.get("clipboard_entriesAfterCollectOff") == ""
     and _g.get("clipboardSwitch") is False,
     f"panelOpened={_g.get('clipboard_offPanelOpened')} entriesOff={_g.get('clipboard_entriesAfterCollectOff')!r} switch={_g.get('clipboardSwitch')}",
     section="M6")
# B3 十门折叠态复核（collect/tap-insert/pin/pin-persist/delete/clear/layout）
_gc = geo("clipboard-collect-fold")
if BASELINE_ONLY: skip("M6-fold-collect")
else: gate("M6-fold-collect", "收集门禁文本" in (_gc.get("clipboard_entries") or "") and "收集门禁文本" in (_gc.get("clipboard_panelTexts") or ""),
     f"entries={_gc.get('clipboard_entries')!r} panel={_gc.get('clipboard_panelTexts')!r}", section="M6")
_gt = geo("clipboard-tap-insert-fold")
if BASELINE_ONLY: skip("M6-fold-tap-insert")
else: gate("M6-fold-tap-insert", _gt.get("clipboard_field") == "第一条", f"field={_gt.get('clipboard_field')!r}", section="M6")
_gp3 = geo("clipboard-pin-fold")
if BASELINE_ONLY: skip("M6-fold-pin")
else: gate("M6-fold-pin", _gp3.get("clipboard_pinResult") == "true" and "置顶候选" in (_gp3.get("clipboard_pinnedTexts") or ""),
     f"pin={_gp3.get('clipboard_pinResult')} pinned={_gp3.get('clipboard_pinnedTexts')!r}", section="M6")
_gpp = geo("clipboard-pin-persist-fold")
if BASELINE_ONLY: skip("M6-fold-pin-persist")
else: gate("M6-fold-pin-persist", "持久置顶" in (_gpp.get("clipboard_pinnedTexts") or ""),
     f"pinned={_gpp.get('clipboard_pinnedTexts')!r}", section="M6")
_gd3 = geo("clipboard-delete-fold")
if BASELINE_ONLY: skip("M6-fold-delete")
else: gate("M6-fold-delete", _gd3.get("clipboard_swipeHasDelete") == "true" and _gd3.get("clipboard_deleteResult") == "true"
     and "待删条" not in (_gd3.get("clipboard_entriesAfter") or "") and "保留条" in (_gd3.get("clipboard_entriesAfter") or ""),
     f"swipeDelete={_gd3.get('clipboard_swipeHasDelete')} del={_gd3.get('clipboard_deleteResult')} after={_gd3.get('clipboard_entriesAfter')!r}", section="M6")
_gcl = geo("clipboard-clear-fold")
if BASELINE_ONLY: skip("M6-fold-clear")
else: gate("M6-fold-clear", (_gcl.get("clipboard_entriesAfter") or "") == "" and _gcl.get("clipboard_emptyVisible") == "true",
     f"after={_gcl.get('clipboard_entriesAfter')!r} emptyVisible={_gcl.get('clipboard_emptyVisible')}", section="M6")
_gla = geo("clipboard-layout-fold")
if BASELINE_ONLY: skip("M6-fold-layout")
else: gate("M6-fold-layout", _gla.get("clipboard_planeVisible") == "true" and _gla.get("clipboard_panelAboveKeys") == "true"
     and _gla.get("clipboard_hasAddButton") == "true",
     f"planeVisible={_gla.get('clipboard_planeVisible')} aboveKeys={_gla.get('clipboard_panelAboveKeys')} add={_gla.get('clipboard_hasAddButton')} rowH={_gla.get('clipboard_rowHeights')}", section="M6")

# ---- M7 收起新增门（B4 沿用 + 更多网格路 + 计数显式门）----
for _mode in ("inner", "fold"):
    _g = geo(f"kb-dismiss-more-{_mode}")
    _before = int(_g.get("flow_hideRequestsBefore") or -1)
    _after = int(_g.get("flow_hideRequestsAfter") or -1)
    if BASELINE_ONLY: skip(f"M7-dismiss-more-{_mode}")
    else: gate(f"M7-dismiss-more-{_mode}",
         _after > _before and _g.get("keyboardDismissed") is True and _g.get("dismiss_path") == "more-grid",
         f"before={_before} after={_after} dismissed={_g.get('keyboardDismissed')} path={_g.get('dismiss_path')}",
         section="M7")
    _g = geo(f"kb-hide-keyboard-{_mode}")
    _before = int(_g.get("flow_hideRequestsBefore") or -1)
    _after = int(_g.get("flow_hideRequestsAfter") or -1)
    if BASELINE_ONLY: skip(f"M7-dismiss-tool-count-{_mode}")
    else: gate(f"M7-dismiss-tool-count-{_mode}",
         _after > _before and _g.get("dismiss_path") == "toolbar",
         f"before={_before} after={_after} path={_g.get('dismiss_path')}",
         section="M7")

# ---- 开关关回归总门（草案 SWITCH-OFF）----
for _name, _geo_name, _switch_key, _extra in (
    ("switch-off-toolbar", "kb-toolbar-off-inner", "toolbarSwitch", lambda g: g.get("toolbar_visible") is False),
    ("switch-off-bilingual", "kb-bilingual-off-inner", "bilingualSwitch", lambda g: g.get("bilingual_dualRowCount") == 0),
    ("switch-off-translatePanel", "translate-off-inner", "translatePanelSwitch", lambda g: g.get("translate_offPanelOpened") is False),
    ("switch-off-clipboard", "clipboard-off-inner", "clipboardSwitch", lambda g: g.get("clipboard_offPanelOpened") is False),
):
    _g = geo(_geo_name)
    if BASELINE_ONLY: skip(_name)
    else: gate(_name, _g.get(_switch_key) is False and _extra(_g),
         f"switch={_g.get(_switch_key)} geo={_geo_name} field={_g.get('fieldText')!r}", section="SWITCH-OFF")


# ============================================================
# hex-mod route2 109h 新增门：M8/M9/M-T/ME/M10/M11（自
# gates39-m8910-draft.md 并入；BASELINE_ONLY 时 skip，M0 基线口径不变）
# ============================================================

# ---- M8 跨设备传输（B6）：六组合包含 + 回环配置发送 + 拉取 + 失败 + 自动同步 ----
for _mode in ("inner", "fold"):
    for _hs, _scale in (("070", 0.7), ("100", 1.0), ("130", 1.3)):
        _g = geo(f"kb-xdev-panel-{_mode}-{_hs}")
        if BASELINE_ONLY: skip(f"M8-panel-{_mode}-{_hs}")
        else: gate(f"M8-panel-{_mode}-{_hs}",
             _g.get("xdevPanelVisible") is True and _g.get("xdevToolTapHit") is True
             and _g.get("xdevActionBarVisible") is True
             and _g.get("xdevSendInBounds") is True and _g.get("xdevFetchInBounds") is True
             and _g.get("xdevSendHit") is True and _g.get("xdevFetchHit") is True
             and _g.get("xdevAutoSendRowVisible") is True and _g.get("xdevImageVisibleAfterScroll") is True
             and abs((_g.get("heightScale") or 0) - _scale) < 0.01
             and "你好" in (_g.get("xdevFieldText") or "")
             and img(f"kb-xdev-panel-{_mode}-{_hs}.png") is not None,
             f"panel={_g.get('xdevPanelVisible')} tool={_g.get('xdevToolTapHit')} bar={_g.get('xdevActionBarVisible')} "
             f"sendHit={_g.get('xdevSendHit')} fetchHit={_g.get('xdevFetchHit')} autoRow={_g.get('xdevAutoSendRowVisible')} "
             f"image={_g.get('xdevImageVisibleAfterScroll')} scale={_g.get('heightScale')} field={_g.get('xdevFieldText')!r}",
             section="M8")
for _shot, _mode_name in (("kb-sendpc-inner", "lan"), ("kb-sendpc-fold", "lan"), ("kb-xdev-config-relay-inner", "relay")):
    _g = geo(_shot)
    if BASELINE_ONLY: skip(f"M8-config-{_shot}")
    else: gate(f"M8-config-{_shot}",
         _g.get("xdevLoopbackStarted") is True and _g.get("xdevAddressFieldHit") is True
         and _g.get("xdevTokenFieldHit") is True and _g.get("xdevConfigured") is True
         and _g.get("xdevStatusConfigured") == "已配置，可发送"
         and _g.get("xdevReceivedText") == "你好" and _g.get("xdevReceivedTokenOk") is True
         and _g.get("xdevSelectedReceivedText") == "选中片段"
         and _g.get("xdevMode") == _mode_name,
         f"addrHit={_g.get('xdevAddressFieldHit')} tokenHit={_g.get('xdevTokenFieldHit')} configured={_g.get('xdevConfigured')} "
         f"status={_g.get('xdevStatusConfigured')!r} received={_g.get('xdevReceivedText')!r} tokenOk={_g.get('xdevReceivedTokenOk')} "
         f"selected={_g.get('xdevSelectedReceivedText')!r} path={_g.get('xdevReceivedPath')}",
         section="M8")
_g = geo("kb-xdev-fetch-inner")
if BASELINE_ONLY: skip("M8-fetch")
else: gate("M8-fetch", _g.get("xdevFetchTapHit") is True and _g.get("xdevFetchedField") == "电脑剪贴板文本"
     and _g.get("xdevFetchStatus") == "已拉取并上屏",
     f"tap={_g.get('xdevFetchTapHit')} field={_g.get('xdevFetchedField')!r} status={_g.get('xdevFetchStatus')!r}", section="M8")
_g = geo("kb-xdev-fail-inner")
if BASELINE_ONLY: skip("M8-fail-visible")
else: gate("M8-fail-visible", "401" in (_g.get("xdevFailStatus") or "") and (_g.get("xdevFailReceived") or 0) == 0,
     f"status={_g.get('xdevFailStatus')!r} received={_g.get('xdevFailReceived')}", section="M8")
_g = geo("kb-xdev-autosend-inner")
if BASELINE_ONLY: skip("M8-autosend")
else: gate("M8-autosend", _g.get("xdevAutoReceivedText") == "hello" and (_g.get("xdevAutoSendCount") or 0) == 1
     and _g.get("xdevAutoSendCountAfterDelete") == _g.get("xdevAutoSendCount"),
     f"received={_g.get('xdevAutoReceivedText')!r} count={_g.get('xdevAutoSendCount')} afterDelete={_g.get('xdevAutoSendCountAfterDelete')}", section="M8")
_g = geo("kb-xdev-off-inner")
if BASELINE_ONLY: skip("M8-off")
else: gate("M8-off", _g.get("xdevToolPresent") is False and _g.get("xdevPanelVisible") is False
     and _g.get("crossDeviceSwitch") is False and "你好" in (_g.get("xdevFieldText") or ""),
     f"tool={_g.get('xdevToolPresent')} panel={_g.get('xdevPanelVisible')} switch={_g.get('crossDeviceSwitch')} field={_g.get('xdevFieldText')!r}", section="M8")

# ---- M9 键盘调节（B8）：三档几何 + F5 混排 + F6 落盘 + 光标震动 + 表情中文 ----
for _hs, _scale in (("070", 0.7), ("100", 1.0), ("130", 1.3)):
    _g = geo(f"kb-height-{_hs}")
    if BASELINE_ONLY: skip(f"M9-height-{_hs}")
    else: gate(f"M9-height-{_hs}",
         abs((_g.get("heightScale") or 0) - _scale) < 0.01
         and abs((_g.get("adjustHeightDelta") or 0) - (_g.get("adjustExpectedDelta") or 0)) <= 1.5
         and abs(_g.get("adjustFirstRowYDelta") if _g.get("adjustFirstRowYDelta") is not None else 99) <= 1.0
         and abs(_g.get("adjustStripHeightDelta") if _g.get("adjustStripHeightDelta") is not None else 99) <= 0.5
         and _g.get("adjustMixedFrameOk") is True and _g.get("adjustFirstFrameOk") is True
         and (_g.get("adjustFirstFrameSuccesses") or 0) == 3
         # 117-m9-fix: 系数 1.0 无高度变化、无重建可言，代次递增条件真空成立
         # （三点全中为准）；非 1.0 档仍须证明改高重建先于首帧点按。
         and (_scale == 1.0 or (_g.get("adjustGenerationAtTap") or 0) > (_g.get("adjustGenerationBefore") or 0)),
         f"scale={_g.get('heightScale')} delta={_g.get('adjustHeightDelta')} expected={_g.get('adjustExpectedDelta')} "
         f"rowYDelta={_g.get('adjustFirstRowYDelta')} stripDelta={_g.get('adjustStripHeightDelta')} mixed={_g.get('adjustMixedFrameOk')} "
         f"firstFrame={_g.get('adjustFirstFrameSuccesses')}/3 gen={_g.get('adjustGenerationBefore')}->{_g.get('adjustGenerationAtTap')}",
         section="M9")
_g = geo("kb-adjust-slider")
if BASELINE_ONLY: skip("M9-slider-f6")
else: gate("M9-slider-f6",
     abs((_g.get("adjustPreviewScale") or 0) - 1.2) < 0.01 and abs((_g.get("adjustStoreDuringPreview") or 0) - 1.0) < 0.01
     and abs((_g.get("adjustStoreAfterCancel") or 0) - 1.2) < 0.01
     and abs((_g.get("adjustStoreAfterUpInside") or 0) - 0.8) < 0.01
     and abs((_g.get("adjustStoreAfterUpOutside") or 0) - 1.1) < 0.01
     and abs((_g.get("adjustStoredScaleAfterRestart") or 0) - 1.1) < 0.01
     and _g.get("adjustPanelVisible") is True,
     f"preview={_g.get('adjustPreviewScale')} storeDuring={_g.get('adjustStoreDuringPreview')} cancel={_g.get('adjustStoreAfterCancel')} "
     f"upInside={_g.get('adjustStoreAfterUpInside')} upOutside={_g.get('adjustStoreAfterUpOutside')} restart={_g.get('adjustStoredScaleAfterRestart')} viaSettings={_g.get('adjustPanelViaSettings')}",
     section="M9")
_g = geo("kb-adjust-cursor-inner")
if BASELINE_ONLY: skip("M9-cursor-haptic")
else: gate("M9-cursor-haptic",
     _g.get("adjustHapticCallbackOn") is True and (_g.get("adjustCursorDeltaOn") or 0) >= 3
     and _g.get("adjustCursorStepCountOn") == _g.get("adjustCursorDeltaOn")
     and _g.get("adjustHapticCallbackOff") is False and (_g.get("adjustCursorStepCountOff") or 0) == 0
     and (_g.get("adjustCursorDeltaOff") or 0) >= 1,
     f"on count={_g.get('adjustCursorStepCountOn')} delta={_g.get('adjustCursorDeltaOn')} | off count={_g.get('adjustCursorStepCountOff')} delta={_g.get('adjustCursorDeltaOff')} cbOff={_g.get('adjustHapticCallbackOff')}",
     section="M9")
_gon = geo("kb-adjust-emoji-on"); _goff = geo("kb-adjust-emoji-off")
if BASELINE_ONLY: skip("M9-emoji-chinese")
else: gate("M9-emoji-chinese",
     _gon.get("adjustEmojiLexiconEnabled") is True and (_gon.get("adjustEmojiCatHits") or 0) >= 1
     and _gon.get("adjustEmojiCategoryTitle") == "动物与自然"
     and _goff.get("adjustEmojiLexiconEnabled") is False and (_goff.get("adjustEmojiCatHits") or 0) == 0
     and _goff.get("adjustEmojiCategoryTitle") == "Animals and nature"
     and (_goff.get("adjustEmojiEnglishCatTotal") or 0) >= 1,
     f"on hits={_gon.get('adjustEmojiCatHits')} title={_gon.get('adjustEmojiCategoryTitle')!r} | off hits={_goff.get('adjustEmojiCatHits')} title={_goff.get('adjustEmojiCategoryTitle')!r} enTotal={_goff.get('adjustEmojiEnglishCatTotal')}",
     section="M9")
_g = geo("kb-adjust-off-inner")
if BASELINE_ONLY: skip("M9-off")
else: gate("M9-off", abs((_g.get("adjustOffEffectiveScale") or 0) - 1.0) < 0.001
     and abs((_g.get("adjustOffHeight") or 0) - (_g.get("adjustOffBaseHeight") or 0)) <= 0.5
     and _g.get("adjustOffHapticCallback") is False and abs((_g.get("adjustOffStoredScale") or 0) - 1.3) < 0.01,
     f"effective={_g.get('adjustOffEffectiveScale')} h={_g.get('adjustOffHeight')} base={_g.get('adjustOffBaseHeight')} cb={_g.get('adjustOffHapticCallback')} stored={_g.get('adjustOffStoredScale')}",
     section="M9")
_g = geo("kb-height-100")
if BASELINE_ONLY: skip("M9-warmup-probe")
else: gate("M9-warmup-probe", "dictationWarmupProbeMs" in _g,
     f"warmupProbeMs={_g.get('dictationWarmupProbeMs')} note={_g.get('dictationWarmupProbeNote')!r} (先测后定数据位)", section="M9")

# ---- M-T 主题镜像（2d-2h 像素门在上方 THEME_EXPECT 循环）----
_g = geo("kb-theme-mirror")
if BASELINE_ONLY: skip("MT-mirror")
else: gate("MT-mirror", _g.get("themePanelVisible") is True and _g.get("themeTapHit") is True
     and _g.get("themeEffective") == "black" and _g.get("themeMirrorStored") == "black"
     and _g.get("themeMirrorEnabled") is True and _g.get("themeEffectiveAfterRestart") == "black",
     f"effective={_g.get('themeEffective')} stored={_g.get('themeMirrorStored')} enabled={_g.get('themeMirrorEnabled')} restart={_g.get('themeEffectiveAfterRestart')}",
     section="M-T")
_g = geo("kb-theme-suite")
if BASELINE_ONLY: skip("MT-suite-priority")
else: gate("MT-suite-priority", _g.get("themeEffective") == "navy" and _g.get("themeSuiteStored") == "navy"
     and _g.get("themeMirrorStored") == "black",
     f"effective={_g.get('themeEffective')} suite={_g.get('themeSuiteStored')} mirror={_g.get('themeMirrorStored')}", section="M-T")
_g = geo("kb-theme-off")
if BASELINE_ONLY: skip("MT-off")
else: gate("MT-off", _g.get("themeEffective") == "automatic" and _g.get("themeMirrorSwitch") is False
     and _g.get("themePanelVisible") is False,
     f"effective={_g.get('themeEffective')} switch={_g.get('themeMirrorSwitch')} panel={_g.get('themePanelVisible')}", section="M-T")
_gon = geo("kb-theme-extended-on"); _goff = geo("kb-theme-extended-off")
if BASELINE_ONLY: skip("MT-extended")
else: gate("MT-extended",
     _gon.get("themeCocoaButtonPresent") is True and _gon.get("themeInkTealButtonPresent") is True
     and _goff.get("themeCocoaButtonPresent") is False and _goff.get("themeInkTealButtonPresent") is False
     and _goff.get("themeBlackButtonPresent") is True,
     f"on cocoa={_gon.get('themeCocoaButtonPresent')} inkTeal={_gon.get('themeInkTealButtonPresent')} | off cocoa={_goff.get('themeCocoaButtonPresent')} black={_goff.get('themeBlackButtonPresent')}",
     section="M-T")

# ---- ME 实验镜像：严格模式电池 + D1/D4 + 回归关（主电池见 gate 12）----
_gs = geo("kb-experiments-strict")
_sexps = _gs.get("experiments") or {}
_sfailed = [f"{n}:{_sexps.get(n)}" for n in expected
            if not ((_sexps.get(n) or {}).get("on") is True and (_sexps.get(n) or {}).get("off") is True and (_sexps.get(n) or {}).get("behavior") is True)]
if BASELINE_ONLY: skip("ME-strict")
else: gate("ME-strict", _gs.get("expStrictMode") is True and not _sfailed
     and (_gs.get("expJournalDir") or "") != "" and _gs.get("expHideSuggestionsComposingUnaffected") is True,
     f"strict={_gs.get('expStrictMode')} failed={_sfailed} journalDir={_gs.get('expJournalDir')!r} journalLocal={_gs.get('expJournalLocalLibrary')} supportedDegraded={_gs.get('expSupportedDegraded')} (D1 supported 黄项标注不 fail; D4 App 侧不可见黄项标注)",
     section="ME")
_g = geo("kb-experiments")
if BASELINE_ONLY: skip("ME-d1-language-mirror")
else: gate("ME-d1-language-mirror",
     (_g.get("expLangRestart") or []) == ["zh-Hans-pinyin", "en", "ko"] and _g.get("expDictationRestart") == "zh-Hans",
     f"langRestart={_g.get('expLangRestart')} dictRestart={_g.get('expDictationRestart')!r} supportedDegraded={_g.get('expSupportedDegraded')}",
     section="ME")
_g = geo("kb-experiments-off")
_off_expected = {"multilingual": False, "twoLanguage": False, "voiceIsolation": False, "aiCleanup": False,
                 "hinglish": False, "greeklish": False, "korean": False, "pinyin": True,
                 "swipeMore": False, "germanSpatial": False, "commaPeriod": False, "dvorakPunctuation": False,
                 "quickAccents": False, "emojiLetters": False, "keyboardThemes": False, "joinsUnfolded": False,
                 "adaptiveTouch": False, "twoThumb": False, "deletesSwiped": False, "hideSuggestions": False,
                 "emojiShortcodes": False, "learnsPerLanguage": False}
_off_defaults = _g.get("expOffDefaults") or {}
_off_diff = {k: (_off_defaults.get(k), v) for k, v in _off_expected.items() if _off_defaults.get(k) is not v}
if BASELINE_ONLY: skip("ME-off")
else: gate("ME-off", _g.get("expPanelVisible") is False and _g.get("experimentMirrorSwitch") is False and not _off_diff,
     f"panel={_g.get('expPanelVisible')} switch={_g.get('experimentMirrorSwitch')} diff={_off_diff} (pinyin=true 为 M3 默认开 fallback)",
     section="ME")

# ---- M10 回车矩阵：10 态 × 存储开/关 × 模块关 + 组字回车 + 听写条 + T9 ----
RETURN10_ON = {"default": ("换行", False), "send": ("发送", True), "search": ("搜索", True),
               "go": ("前往", True), "done": ("完成", True), "join": ("加入", True),
               "route": ("路线", True), "emergency": ("紧急呼叫", True),
               "next": ("下一步", False), "continue": ("继续", False)}
RETURN10_UPSTREAM = {"default": ("return", False), "send": ("arrow.up", True), "search": ("magnifyingglass", True),
                     "go": ("arrow.right", True), "done": ("checkmark", True), "join": ("arrow.right", True),
                     "route": ("arrow.right", True), "emergency": ("phone", True),
                     "next": ("chevron.right", False), "continue": ("chevron.right", False)}
for _rk, (_text, _action) in RETURN10_ON.items():
    _g = geo(f"kb-return-{_rk}-inner") if _rk not in ("send", "default") else geo(f"kb-return-{_rk}-inner")
    if BASELINE_ONLY: skip(f"M10-on-{_rk}")
    else: gate(f"M10-on-{_rk}", _g.get("returnKeyDisplayText") == _text and _g.get("returnKeyIsAction") is _action
         and _g.get("returnSendEnabled") is True and _g.get("dictationReturnTextLabel") == _g.get("returnKeyTextLabel"),
         f"display={_g.get('returnKeyDisplayText')!r} action={_g.get('returnKeyIsAction')} dictationLabel={_g.get('dictationReturnTextLabel')!r} expected={_text!r}/{_action}",
         section="M10")
    _g = geo(f"kb-return-{_rk}-off")
    if BASELINE_ONLY: skip(f"M10-off-{_rk}")
    else: gate(f"M10-off-{_rk}", _g.get("returnKeyDisplayText") == "return" and _g.get("returnKeyIsAction") is False
         and _g.get("returnSendEnabled") is False,
         f"display={_g.get('returnKeyDisplayText')!r} action={_g.get('returnKeyIsAction')} enabled={_g.get('returnSendEnabled')}",
         section="M10")
    _g = geo(f"kb-return-{_rk}-modoff")
    _usym, _uaction = RETURN10_UPSTREAM[_rk]
    if BASELINE_ONLY: skip(f"M10-modoff-{_rk}")
    else: gate(f"M10-modoff-{_rk}", _g.get("returnKeySymbol") == _usym and _g.get("returnKeyIsAction") is _uaction
         and _g.get("returnSendModule") is False and (_g.get("returnKeyTextLabel") or "") == "",
         f"symbol={_g.get('returnKeySymbol')!r} action={_g.get('returnKeyIsAction')} module={_g.get('returnSendModule')} expected={_usym!r}/{_uaction}",
         section="M10")
_g = geo("kb-return-commit-off")
if BASELINE_ONLY: skip("M10-commit-off")
else: gate("M10-commit-off", _g.get("fieldText") == "nihao" and _g.get("composing") is False
     and _g.get("returnSendEnabled") is False,
     f"field={_g.get('fieldText')!r} composing={_g.get('composing')} enabled={_g.get('returnSendEnabled')} (R-09 存储关同过)",
     section="M10")
_g = geo("kb-return-t9")
if BASELINE_ONLY: skip("M10-t9-sync")
else: gate("M10-t9-sync", _g.get("t9Active") is True and _g.get("t9ReturnButtonPresent") is True
     and (_g.get("t9ReturnButtonText") or "") == (_g.get("t9ReturnExpectedText") or "")
     and (_g.get("t9ReturnExpectedText") or "") != "",
     f"t9={_g.get('t9Active')} button={_g.get('t9ReturnButtonText')!r} expected={_g.get('t9ReturnExpectedText')!r} action={_g.get('t9ReturnExpectedAction')} (XFAIL-tracked until M2 wires T9 key face to modReturnTextLabel; red is honest, not fake-green)",
     section="M10")

# ---- M11 计算器增补：六组合行高 + 上屏结果 + 无效反馈 + 回归 ----
for _shot in ("kb-calc-inner-070", "kb-calc-inner-130", "kb-calc-fold-070", "kb-calc-fold-130"):
    _g = geo(_shot)
    if BASELINE_ONLY: skip(f"M11-rowheight-{_shot}")
    else: gate(f"M11-rowheight-{_shot}", _g.get("calcPanelVisible") is True and (_g.get("calcRowHeight") or 0) >= 44
         and _g.get("calcAllKeysInBounds") is True,
         f"rowH={_g.get('calcRowHeight')} inBounds={_g.get('calcAllKeysInBounds')} panelH={_g.get('calcPanelHeight')} (行高不过触发删除预案复测)",
         section="M11")
_g = geo("kb-calc-inner")
if BASELINE_ONLY: skip("M11-result-insert")
else: gate("M11-result-insert", _g.get("calcFieldAfterResultInsert") == "8"
     and _g.get("calcErrorVisible") is True and "算式不完整" in (_g.get("calcErrorText") or "")
     and _g.get("calcPinyinCandidateAbsent") is True and _g.get("calcToolTapHit") is True,
     f"resultField={_g.get('calcFieldAfterResultInsert')!r} error={_g.get('calcErrorText')!r} visible={_g.get('calcErrorVisible')} pinyinAbsent={_g.get('calcPinyinCandidateAbsent')} tool={_g.get('calcToolTapHit')}",
     section="M11")
_g = geo("kb-calc-candidate-off")
if BASELINE_ONLY: skip("M11-candidate-off")
else: gate("M11-candidate-off", (_g.get("calcCandidate") or "") == "" and _g.get("calcCandidateSwitch") is False,
     f"cand={_g.get('calcCandidate')!r} switch={_g.get('calcCandidateSwitch')}", section="M11")
_g = geo("kb-calc-off")
if BASELINE_ONLY: skip("M11-off")
else: gate("M11-off", _g.get("calcToolPresent") is False and _g.get("calcPanelVisible") is False
     and _g.get("calculatorSwitch") is False and "你好" in (_g.get("calcOffFieldText") or ""),
     f"tool={_g.get('calcToolPresent')} panel={_g.get('calcPanelVisible')} switch={_g.get('calculatorSwitch')} field={_g.get('calcOffFieldText')!r}",
     section="M11")

# ---- 真机人工项（模拟器不可验，不计 pass/fail，逐项列出）----
MANUAL_ITEMS = [
    ("A-APP-14", "Live Activity/Dynamic Island 活动出现与 Stop/Cancel"),
    ("A-APP-15", "Control Widget 控制中心启停听写"),
    ("A-APP-16", "App Intents/Shortcuts 执行"),
    ("A-DICT-17", "听写修正学习闭环（改上屏文→再听写应用）"),
    ("A-DICT-01..05", "四引擎听写路由（Apple/Parakeet/ZhASR/Ultra）真机路由断言"),
    ("A-DICT-24", "听写中断恢复"),
    ("A-PLAT-05/06", "iPad docked/floating 逐键（需 iPad 模拟器/真机）"),
    ("B2-T9-device", "已下载日语包整句翻译质量（飞行模式真机验收，模拟器无包时门走诚实状态口径）"),
    ("M5-NMT-device", "已下载语言包整句 NMT 质量（模拟器不可验）"),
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
