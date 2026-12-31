"""Check appearance assets, semantic exceptions and layout budgets without Apple SDKs."""
import argparse
import hashlib
import json
import re
import struct
import xml.etree.ElementTree as ET
import zlib
from pathlib import Path

root = Path(__file__).resolve().parents[1]
files = {f.name: f.read_text(encoding="utf8") for f in (root/"App").glob("*.swift")}
assets = root/"Resources/Assets.xcassets"
appearance = (root/"Core/Appearance.swift").read_text(encoding="utf8")
parser = argparse.ArgumentParser()
parser.add_argument("--spec", type=Path, help="read-only directory containing the approved iOS tokens")
parser.add_argument("--changes-only", action="store_true", help="Run only the v2.6 palette, contour and contrast checks")
args = parser.parse_args()
colors = {}
for name, body in re.findall(r"private static let (\w+) = Palette\((.*?)\n    \)", appearance, re.S):
    pairs = re.findall(r"(\w+):\s*(0x[0-9a-fA-F]{6}|\d+\.\d+)", body)
    colors[name] = {k: int(v, 16) if v.startswith("0x") else float(v) for k,v in pairs}
    assert len(colors[name]) == len(pairs)
assert set(colors) == {"airLight", "airDark", "softLight", "softDark"}
tags = []
for line in appearance.splitlines():
    if "zhName:" in line and "lightDot:" in line:
        tag = {k: v if v else "#" + rgb for k,v,rgb in re.findall(r'(\w+): (?:"([^"]+)"|0x([0-9A-F]{6}))', line)}
        assert tag.pop("lightHex") == tag["lightDot"]
        tags.append(tag)
assert len(tags) == 8
fingerprint = hashlib.sha256(json.dumps([colors,tags],sort_keys=True,ensure_ascii=False).encode()).hexdigest()
assert fingerprint == "06c2c69df5746b2da2e6f2df98f96d44d27f50273bee541ccd7cb8a2cc6ad2ac", "unreviewed palette change " + fingerprint

if args.spec:
    spec = json.loads((args.spec / "tokens.json").read_text(encoding="utf8"))
    assert spec["meta"]["version"] == "2.6.0"
    assert tags == spec["tagPalette"]
    # Match all native fields, including rgba opacity, independently of the fingerprint.
    renamed = {"inkOnHeroPrimary":"heroInkPrimary", "inkOnHeroSecondary":"heroInkSecondary",
               "inkOnHeroMuted":"heroInkMuted", "inkOnHeroIcon":"heroInkIcon",
               "dividerOnHero":"heroDivider",
               "statusUpOnHeroBg":"heroStatusUpBg", "statusUpOnHeroFg":"heroStatusUpFg"}
    opacity = {"bgCard":"bgCardAlpha","bgHero":"bgHeroAlpha","bgSubtle":"bgSubtleAlpha",
               "bgFocusRow":"bgFocusAlpha","cardHairlineStroke":"cardHairlineAlpha",
               "cardEditingFocusStroke":"cardEditingFocusAlpha","cardShadow":"cardShadowAlpha",
               "dockActiveHaloRim":"dockActiveHaloRimAlpha",
               "hairlineDivider":"hairlineAlpha","dividerOnHero":"heroDividerAlpha",
               "chartSelectionBand":"chartSelectionAlpha",
               "ringTrack":"ringTrackAlpha","dockBg":"dockBgAlpha","dockRim":"dockRimAlpha",
               "dockActiveHalo":"dockActiveHaloAlpha"}
    count = 0
    for preset,prefix in [("air_glass","air"),("soft_monolith","soft")]:
        for mode in ("light","dark"):
            fields = colors[prefix + mode.title()]
            for key, token in spec["presets"][preset][mode].items():
                if key == "dockBgUsageNote": continue
                field = renamed.get(key, key.removesuffix("Hex"))
                if key in ("bgCard","bgHero","dockBg"): field += "Tint"
                if token.startswith("#"):
                    rgb, alpha = int(token[1:],16), 1.0
                else:
                    if key == "cardShadow":
                        assert token.startswith("0 4px 16px rgba(")
                        token = token.split("rgba(", 1)[1]
                    red, green, blue, value = re.findall(r"[\d.]+", token)
                    rgb, alpha = int(red)*65536 + int(green)*256 + int(blue), float(value)
                assert fields[field] == rgb, (prefix,mode,key,token)
                if key in opacity: assert fields[opacity[key]] == alpha, (prefix,mode,key,alpha)
                count += 1
    print(f"PASS   Matched {count} authoritative v2.6.0 color and alpha tokens and 8 named swatches")

def luminance(rgb):
    def linear(shift):
        v = ((rgb >> shift) & 255) / 255
        return v / 12.92 if v <= .04045 else ((v + .055) / 1.055) ** 2.4
    return .2126 * linear(16) + .7152 * linear(8) + .0722 * linear(0)

results = {}
def require(name, fg, bg, minimum=4.5):
    a,b = sorted([luminance(fg),luminance(bg)])
    ratio = (b + .05) / (a + .05)
    assert ratio >= minimum, (name, hex(fg), hex(bg), ratio, minimum)
    results.setdefault(minimum,[]).append((ratio,name))
    return ratio

def composite(fg, bg, alpha):
    return sum(int(((fg >> k) & 255) * alpha + ((bg >> k) & 255) * (1 - alpha) + 0.5) << k
               for k in (16, 8, 0))

styles = files["Styles.swift"]
surface = styles.split("private struct AirSurfaceModifier:", 1)[1].split("struct TopBarSurface:", 1)[0]
assert "specularTopEdge" not in appearance and "Color.black.frame(height: 2)" not in styles
assert "content.clipShape(shape)" in surface and "shape.fill(fill)" in surface
assert "shape.strokeBorder(border" in surface and surface.count(".shadow(") == 1
assert "editing ? .cardEditingFocusStroke : .cardHairlineStroke" in surface
assert "AirSurfaceModifier(radius: CXRadius.hero, shadow: true, hero: true)" in styles
editor = files["TaskCard.swift"].split("func taskSurface(", 1)[1].split("\n}", 1)[0]
assert "plate(radius, editing: true)" in editor and ".shadow(" not in editor and ".stroke(" not in editor
assert "let lensFill: Color = reduceTransparency ? .opaqueDockHalo : .dockActiveHalo" in files["Dock.swift"]
assert "Capsule().strokeBorder(Color.opaqueDockHaloBorder, lineWidth: 1)" in files["Dock.swift"]
assert "Capsule().strokeBorder(Color.dockActiveHaloRim" in files["Dock.swift"]
for name,p in colors.items():
    lens = composite(p["dockActiveHalo"], p["dockBgEffective"], p["dockActiveHaloAlpha"])
    # Allow a single 8-bit rounding step in the design's pre-composited reference.
    assert all(abs((lens >> k & 255) - (p["dockActiveHaloEffective"] >> k & 255)) <= 1 for k in (16, 8, 0))
    require(name+".dockActiveLabel", p["dockIconActive"], lens)
    require(name+".opaqueLens", p["dockIconActive"], p["dockActiveHaloReduceTransparencyBg"])
    for role in ("statusAlertFg", "statusWarnFg", "accentSignal"):
        require(name+".compact."+role, p[role], p["bgCanvas"])
assert sum(map(len, results.values())) == 20
print("PASS   Shared card contour, editing stroke and 20 v2.6 static foreground pairs across four palettes")
if args.changes_only:
    raise SystemExit(0)

# Keep the complete 183-pair legacy gate independent of these 20 new checks.
results.clear()

# Pinned original landscapes generated with Tools/scenes.cjs.
approved = {
    "forest": ("雾青山林", "146553", "12f1d6822cbd60e239752a56f9a6f47a26721257a11a0df9a0ba5609a80cffd9"),
    "sea": ("晴空海岸", "00668b", "7eb001f07027be2b26cd278c7d011ec74a88623038a4195cf1702998ae0e8bc8"),
    "sand": ("暖砂", "904b22", "c4272ac241562257c79db8a084d1f6040ac80298a5a338203af3541ffeb9b749"),
    "dusk": ("淡紫暮光", "70449e", "86a634d25deecc96de945418fb0c7a7ead96f64d1780be6777f68e1fc0cfb5dc"),
}
mismatches = []
for key, (name, button, digest) in approved.items():
    directory = assets/f"Scene-{key}.imageset"
    entry, = json.loads((directory/"Contents.json").read_bytes())["images"]
    assert entry["idiom"] == "universal" and entry["filename"] == "sky.png", key
    data = (directory/entry["filename"]).read_bytes()
    actual = hashlib.sha256(data).hexdigest()
    if actual != digest:
        found = next((k for k, v in approved.items() if v[2] == actual), actual)
        mismatches.append(f"{key} loaded {found}")
    assert data.startswith(b"\x89PNG\r\n\x1a\n") and struct.unpack(">II", data[16:24]) == (1290, 570)
    offset = 8
    while offset < len(data):
        size = int.from_bytes(data[offset:offset+4], "big")
        end = offset + 8 + size
        assert zlib.crc32(data[offset+4:end]) == int.from_bytes(data[end:end+4], "big")
        offset = end + 4
    assert data[-8:-4] == b"IEND" and offset == len(data)
if mismatches:
    raise SystemExit("FAIL   Scene content mismatch: " + ", ".join(mismatches))
print("PASS   Preserved and CRC-verified legacy art")
icons = list(assets.glob("cx-*.imageset"))
assert (assets/"cx-sun.imageset").exists()
microphone = assets/"cx-MicFilled.imageset"
mic = json.loads((microphone/"Contents.json").read_bytes())
assert mic["properties"]["template-rendering-intent"] == "template"
assert mic["properties"]["preserves-vector-representation"]
assert "单次听写" in files["Dock.swift"]
assert "meter.height(" in files["Dock.swift"]
for icon in icons:
    for entry in json.loads((icon/"Contents.json").read_bytes())["images"]:
        if "filename" in entry:
            ET.parse(icon/entry["filename"])
print(f"PASS   Four 1290x570 skies and {len(icons)} SVG icon sets")
for name,p in colors.items():
    card = p["bgCardEffective"]
    for role in ("inkPrimary","inkSecondary","inkMuted","inkPlaceholder","accentSignal","chartPercentileLabel"):
        require(name+"."+role, p[role], card)
    for prefix in ("btnStrongPrimary","btnStrongPressed","btnStrongLoading","btnStrongDisabled","btnPrimary","btnSecondary",
                   "statusUp","statusWarn","statusAlert","marketUp","marketDown"):
        require(name+"."+prefix,p[prefix+"Fg"],p[prefix+"Bg"])
    for role in ("borderInput","chartTrendUp","chartTrendDown","chartTrendFlat","chartPercentileLine","chartEtfLow","chartEtfHigh"):
        require(name+"."+role,p[role],card,3)
    for role in ("dockIcon","dockIconActive"):
        require(name+"."+role,p[role],p["dockBgEffective"],3)
    require(name+".starlight",p["starlightAiOrbFg"],p["dockBgEffective"])
    require(name+".starlightSolid",p["starlightAiOrbReduceTransparencyFg"],p["reduceTransparencyCardBg"])
    require(name+".inputCanvas",p["borderInput"],p["bgCanvas"],3)
    mode = "dark" if name.endswith("Dark") else "light"
    for tag in tags:
        dot, check = [int(tag[mode+suffix][1:],16) for suffix in ("Dot","CheckFg")]
        require(name+"."+tag["id"],dot,card,3)
        require(name+"."+tag["id"]+".tick",check,dot,7 if mode == "dark" else 3)
p = colors["softLight"]
require("softLight.heroInk",p["heroInkPrimary"],p["bgHeroEffective"])
require("softLight.heroSub",p["heroInkSecondary"],p["bgHeroEffective"])
require("softLight.heroStatus",p["heroStatusUpFg"],p["heroStatusUpBg"])
assert sum(map(len, results.values())) == 183
for gate,pairs in sorted(results.items()):
    minimum, role = min(pairs)
    print(f"PASS   {len(pairs):3d} pairs >= {gate}:1, lowest {role} {minimum:.3f}:1")
# Check how the shared palettes are actually layered. Foreground labels need a higher minimum than icons.
assert "smoked" not in files["Dock.swift"] and "smoked" not in files["Styles.swift"]
for role, token in (("disabledInk", "disabledRowTitleFg"), ("disabledHint", "disabledRowSubtitleFg"),
                    ("disabledIcon", "disabledRowIconFg")):
    assert f"static var {role}: Color {{ adaptive(palette.{token}, dark: darkPalette.{token}) }}" in files["Styles.swift"]
    assert re.search(r"!enabled \? (?:Color)?\." + role + r"\b", files["Settings.swift"])
assert "if showChevron && !destructive && enabled" in files["Settings.swift"]
assert ".buttonStyle(SettingLinkStyle())" in files["Settings.swift"]
submit = files["TaskCard.swift"].split("private func editHeader()", 1)[1].split('cxID("task.submit")', 1)[0]
assert ".buttonStyle(CapsuleActionStyle())" in submit and ".disabled(!canSubmit)" in submit
assert "let foreground: Color = !enabled ? .btnStrongDisabledFg" in files["Styles.swift"]
assert "let fill: Color = !enabled ? .btnStrongDisabledBg" in files["Styles.swift"]
assert "Color.white" not in files["TaskPage.swift"] and 'Mark("check", 15, .white)' not in files["TaskActions.swift"]
baseline = {gate: len(pairs) for gate, pairs in results.items()}
for name,p in colors.items():
    for prefix in ("heroMarketUp", "heroMarketDown"):
        require(name+"."+prefix,p[prefix+"Fg"],p[prefix+"Bg"])
    for role in ("heroChartUp","heroChartDown"):
        require(name+"."+role,p[role],p["bgHeroEffective"],3)
    for role in ("inkPrimary","inkSecondary","inkMuted","inkPlaceholder","accentSignal"):
        require(name+".opaque."+role,p[role],p["reduceTransparencyCardBg"])
    base = p["dockBgEffective"]
    lens = composite(p["dockActiveHalo"], base, p["dockActiveHaloAlpha"])
    require(name+".dockLabel",p["dockIcon"],base)
    require(name+".dockActiveLabel",p["dockIconActive"],lens)
    require(name+".softAccent",p["accentSignal"],p["accentSoftBg"])
    require(name+".opaqueInput",p["borderInput"],p["reduceTransparencyCardBg"],3)
    dark = name.endswith("Dark")
    thumb = p["btnSecondaryBg" if dark else "reduceTransparencyCardBg"]
    track = p["btnStrongDisabledBg"]
    require(name+".segmentLabel", p["inkMuted"], track)
    for role in ("inkPrimary", "marketUpFg", "marketDownFg"):
        require(name+".segment."+role, p[role], thumb)
    hero_track = composite(p["heroInkPrimary"], p["bgHeroEffective"], .08)
    if dark:
        for bg in (track, thumb, hero_track, p["reduceTransparencyCardBg"]):
            require(name+".segmentStroke."+hex(bg), p["inkMuted"], bg, 3)
    if name == "softLight":
        require(name+".obsidianText", p["heroInkPrimary"], 0x2D323E)
        for bg in (hero_track, 0x2D323E):
            require(name+".obsidianStroke."+hex(bg), p["heroInkSecondary"], bg, 3)
        # AirHeroCard keeps the light canvas but resolves its content in dark mode.
        assert r".environment(\.colorScheme, isObsidian ? .dark : scheme)" in files["Styles.swift"]
        runtime = colors["softDark"]
        runtime_track = composite(runtime["heroInkPrimary"], p["bgHeroEffective"], .08)
        require(name+".renderedArrow", runtime["heroInkSecondary"], p["bgHeroEffective"])
        require(name+".renderedText", runtime["heroInkPrimary"], 0x2D323E)
        require(name+".renderedLabel", runtime["heroInkSecondary"], runtime_track)
        for bg in (runtime_track, 0x2D323E):
            require(name+".renderedStroke."+hex(bg), runtime["heroInkSecondary"], bg, 3)
    for bg in ("bgCardEffective", "reduceTransparencyCardBg"):
        surface = name + "." + bg
        ratio = require(surface+".disabledInk", p["disabledRowTitleFg"], p[bg], 4.5)
        assert ratio <= 5.2, (surface, "disabled title is too close to normal text", ratio)
        require(surface+".disabledHint", p["disabledRowSubtitleFg"], p[bg], 3.8)
        require(surface+".disabledIcon", p["disabledRowIconFg"], p[bg], 3.0)
    require(name+".heroMuted", p["heroInkMuted"], p["bgHeroEffective"], 4.5)
    require(name+".heroIcon", p["heroInkIcon"], p["bgHeroEffective"], 4.5)
    subtle = composite(p["bgSubtle"],p["bgCanvas"],p["bgSubtleAlpha"])
    for surface, bg in [("canvas",p["bgCanvas"]), ("glow",p["bgCanvasGlow"]), ("subtle",subtle)]:
        for role in ("inkSecondary","inkMuted","inkPlaceholder","accentSignal"):
            require(name+"."+surface+"."+role,p[role],bg)
        if surface != "canvas":
            require(name+"."+surface+".borderInput",p["borderInput"],bg,3)
for gate, pairs in sorted(results.items()):
    extra = pairs[baseline.get(gate, 0):]
    if extra:
        minimum, role = min(extra)
        print(f"PASS   {len(extra):3d} additional pairs >= {gate}:1, lowest {role} {minimum:.3f}:1")
print("PASS   Additional hero directions, glass labels, backgrounds and opaque controls")
brand = assets/"LayoLinkMark.imageset"
entry, = json.loads((brand/"Contents.json").read_text("utf8"))["images"]
drawing = brand / entry["filename"]
assert drawing.read_bytes() == (root/"Brand/LayoLink-Mark.svg").read_bytes()
assert ET.parse(drawing).getroot().get("viewBox") == "0 0 671 744"
signature = assets / "LayoLinkSignature.imageset/LayoLinkSignature.svg"
assert ET.parse(signature).getroot().get("viewBox") == "0 0 1427 783"
for source in files.values():
    # Review the mark and its call sites, including the app switcher privacy cover.
    for modifiers in re.findall(r'(?:LayoBrandMark\(height: |Image\("LayoLink(?:Mark|Signature)")[^\n]*(?:\n[ \t]+\.[^\n]+)*', source):
        assert not any(effect in modifiers for effect in (".opacity(", ".colorMultiply(", ".hueRotation("))
for name in ["Styles.swift", "ChaoXiApp.swift"]:
    assert ".foregroundStyle(colorScheme == .dark ? Color.white : Color.black)" in files[name]
path, = re.findall(rb"<path\b[^>]+/>", drawing.read_bytes())
assert hashlib.sha256(path).hexdigest() == "0c41414622bb117a57cef41cd574be0647ca9cc7d60e2ef7070d9b0f43f62ad3"
assert hashlib.sha256((assets/"AppIcon.appiconset/LayoLink.png").read_bytes()).hexdigest() == (
    "100f511188d784b6d0be494b578308aeef4ba898499b99ae7fad1509cfe182b3")
header = files["Styles.swift"].split("private struct HomeSettings:", 1)[1].split("@MainActor private func homeDate", 1)[0]
assert 'app.go(.settings)' in header and '.cxID("settings")' in header
metrics = (root/"Core/Interaction.swift").read_text(encoding="utf8").split("enum ToolbarMetrics {", 1)[1].split("}", 1)[0]
assert re.search(r"static let brandHeight: CGFloat = 22\s*$", metrics, re.M)
assert re.search(r"static let diameter: CGFloat = 44\s*$", metrics, re.M)
assert "LayoBrandMark(height: markHeight)" in header
# The original vector is a closed polyline. Verify all vertices, including the
# furthest diagonal rather than just four points on the horizontal/vertical axes.
original, = re.findall(rb'\sd="([^"]+)"', path)
assert re.fullmatch(rb'(?:[LM][\d.]+ [\d.]+|Z)+', original)
points = [(float(x), float(y)) for x,y in re.findall(rb'[LM]([\d.]+) ([\d.]+)', original)]
assert len(points) == 2205
width, height = (max(v)-min(v) for v in zip(*points))
geometry = (root/"Core/Interaction.swift").read_text("utf8").split("enum BrandMarkGeometry {", 1)[1].split("\n}",1)[0]
for k,v in (("pathHeight",height),("pathWidth",width)):
    assert f"static let {k}: CGFloat = {v:.2f}" in geometry
assert "let scale = height / pathHeight" in geometry and "width: 671 * scale, height: 744 * scale" in geometry
assert "BrandMarkGeometry.canvas(for: height)" in files["Styles.swift"]
scale = 22/height
clearance = 22 - max(((x-335.5)**2+(y-372)**2)**.5*scale for x,y in points)
assert abs(width*scale-19.8)<.25 and abs(height*scale-22)<.001 and clearance>=9
print(f"PASS   {len(points)} network-L vertices, visible {width*scale:.3f}x{height*scale:.3f}pt, radial clearance {clearance:.3f}pt")
for step in range(65):
    diameter = 56 - 12 * step / 64
    optical = 32 - 10 * step / 64
    scale = optical / height
    clearance = diameter/2 - max(((x-335.5)**2+(y-372)**2)**.5*scale for x,y in points)
    assert abs(height*scale-optical) < .001 and clearance >= 9
    assert abs(width*scale - optical*598.77/672.34) < .001
    assert 744 * scale + optical/4 <= diameter
print("PASS   65 root settings diameters, uncropped 32→22pt ink and >=9pt radial clearance")

# The narrowest outer stroke is only 2.32 source units wide (0.33 px
# even at 32 pt @3x). Derive the high-contrast screenshot reference from
# the original even-odd path, independently of simulator measurements.
def check_brand_ink():
    from itertools import product
    from math import ceil, floor
    from statistics import median

    contours = [[(float(x), float(y)) for x, y in re.findall(rb"[LM]([\d.]+) ([\d.]+)", part)]
                for part in original.split(b"Z") if part]
    assert len(contours) == 160 and sum(map(len, contours)) == 2205

    def strong_width(size, density, dx, dy):
        scale = size * density / height
        ox, oy = dx - 335.5 * scale, dy - 372 * scale
        # Integrate the exact horizontal span at 20 subrows per device pixel.
        subrows, cuts = 20, {}
        for polygon in contours:
            for (xa, ya), (xb, yb) in zip(polygon, polygon[1:] + polygon[:1]):
                if ya > yb:
                    xa, ya, xb, yb = xb, yb, xa, ya
                if ya == yb:
                    continue
                start, end = (ceil((oy + scale*v)*subrows - .5) for v in (ya, yb))
                for j in range(start, end):
                    y = ((j+.5)/subrows - oy)/scale
                    x = ox + scale * (xa + (y-ya) * (xb-xa) / (yb-ya))
                    cuts.setdefault(j, []).append(x)
        coverage = {}
        for j, crossings in cuts.items():
            crossings.sort()
            assert len(crossings) % 2 == 0
            for start, end in zip(crossings[::2], crossings[1::2]):
                for x in range(floor(start), ceil(end)):
                    cell = (x, j//subrows)
                    span = min(end, x+1) - max(start, x)
                    coverage[cell] = coverage.get(cell, 0) + span/subrows
        columns = [x for (x, y), area in coverage.items() if area >= 105/255]
        return (max(columns) - min(columns) + 1) / density

    phases = (0, .25, .5, .75)
    for size in (32, 27, 22):
        widths = [strong_width(size, density, x, y)
                  for density, x, y in product((2, 3), phases, phases)]
        expected = 26 + (52/3 - 26) * ((32 - size)/10)
        assert max(abs(w - expected) for w in widths) <= 1.5
        if size != 27:
            assert abs(median(widths) - expected) < .001


check_brand_ink()
print("PASS   160 contours, 2x/3x high-contrast settings widths at 96 subpixel placements")
assert header.count("frame(width: diameter, height: diameter)") == 2
assert "frame(width: ToolbarMetrics.diameter, height: ToolbarMetrics.diameter)" in files["Panels.swift"]
assert ".glassEffect(.regular.interactive(!still), in: .circle)" in header
assert "ThemeBadge" not in files["Settings.swift"]
assert files["Tasks.swift"].count("HomeFeed(title:") == 2 and files["Portfolio.swift"].count("HomeFeed(title:") == 1
assert "HomeSyncButton(status:" in files["Styles.swift"] and ".task(id: app.linkBusy)" in files["Styles.swift"]
assert '.cxID("home.sync")' in files["PhoneSync.swift"]
assert all(".taskSectionAnchor(group," in files[name] for name in ["Tasks.swift", "TaskPage.swift"])
for name in ("Tasks.swift", "TaskPage.swift"):
    assert ".taskAnchor(.context, when: editingID != nil)" in files[name]
    assert "editing: editingID != nil" in files[name]
    assert ".taskSlot(" in files[name] and "selected: editingID" in files[name]
assert ".pageMargins()" in files["TaskCard.swift"]
assert 'tabBarMinimizeBehavior' not in "".join(files.values())
assert not any(re.search(r'"[^"\n]*(?:LayoDS|v2\.[345]|Apple 智能|从思源创建)', x, re.I) for x in files.values())
for width in (320,360,375,390,402,430,440):
    inset = 16 if width <= 360 else 20
    orb = 48 if width <= 360 else 54
    assert (width - 2 * inset - 2 * orb - 16 - 8) / 3 >= 44, width
    assert width - 2 * (inset + 16.5) >= 5 * 44 + 4 * 2 + 2 * 3, width
print("PASS   Brand vector, app icon, adaptive network-L glass, native detail bars, anchored editors and 320–440pt touch budgets")
