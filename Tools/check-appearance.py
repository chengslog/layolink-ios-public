"""Check appearance assets, semantic exceptions and layout budgets without Apple SDKs."""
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
# Pinned original landscapes generated with Tools/scenes.cjs.
approved = {
    "forest": ("雾青山林", "146553", "12f1d6822cbd60e239752a56f9a6f47a26721257a11a0df9a0ba5609a80cffd9"),
    "sea": ("晴空海岸", "00668b", "7eb001f07027be2b26cd278c7d011ec74a88623038a4195cf1702998ae0e8bc8"),
    "sand": ("暖砂", "904b22", "c4272ac241562257c79db8a084d1f6040ac80298a5a338203af3541ffeb9b749"),
    "dusk": ("淡紫暮光", "70449e", "86a634d25deecc96de945418fb0c7a7ead96f64d1780be6777f68e1fc0cfb5dc"),
}
appearance = (root/"Core/Appearance.swift").read_text(encoding="utf8")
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


import argparse

parser = argparse.ArgumentParser()
parser.add_argument("--spec", type=Path, help="read-only directory containing the approved iOS tokens")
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
assert fingerprint == "4049d1f880b47df132dadc23e300e1bc40ebd3ce0f6bfc0856c74793711812d0", "unreviewed palette change " + fingerprint

# Owner-approved Build 50 light-fog bright glass override for soft_monolith light dock
# (design-system spec sync follows real-device sign-off).
SOFT_LIGHT_DOCK_OVERRIDES = {
    "dockBg": (0xFFFFFF, 0.36),
    "dockBgEffectiveHex": (0xF5F6F9, 1.0),
    "dockRim": (0xFFFFFF, 0.94),
    "dockIcon": (0x4A5160, 1.0),
    "dockIconActive": (0x13151B, 1.0),
    "dockActiveHalo": (0xFFFFFF, 0.68),
    "starlightAiOrbFg": (0x463DD4, 1.0),
}

if args.spec:
    spec = json.loads((args.spec / "tokens.json").read_text(encoding="utf8"))
    assert spec["meta"]["version"] == "2.4.0"
    assert tags == spec["tagPalette"]
    # Match all native fields, including rgba opacity, independently of the fingerprint.
    renamed = {"inkOnHeroPrimary":"heroInkPrimary", "inkOnHeroSecondary":"heroInkSecondary",
               "statusUpOnHeroBg":"heroStatusUpBg", "statusUpOnHeroFg":"heroStatusUpFg"}
    opacity = {"bgCard":"bgCardAlpha","bgHero":"bgHeroAlpha","bgSubtle":"bgSubtleAlpha",
               "bgFocusRow":"bgFocusAlpha","specularTopEdge":"specularTopAlpha",
               "hairlineDivider":"hairlineAlpha","chartSelectionBand":"chartSelectionAlpha",
               "ringTrack":"ringTrackAlpha","dockBg":"dockBgAlpha","dockRim":"dockRimAlpha",
               "dockActiveHalo":"dockActiveHaloAlpha"}
    count = 0
    for preset,prefix in [("air_glass","air"),("soft_monolith","soft")]:
        for mode in ("light","dark"):
            fields = colors[prefix + mode.title()]
            for key, token in spec["presets"][preset][mode].items():
                field = renamed.get(key, key.removesuffix("Hex"))
                if key in ("bgCard","bgHero","dockBg"): field += "Tint"
                if preset == "soft_monolith" and mode == "light" and key in SOFT_LIGHT_DOCK_OVERRIDES:
                    rgb, alpha = SOFT_LIGHT_DOCK_OVERRIDES[key]
                elif token.startswith("#"):
                    rgb, alpha = int(token[1:],16), 1.0
                else:
                    red, green, blue, value = re.findall(r"[\d.]+", token)
                    rgb, alpha = int(red)*65536 + int(green)*256 + int(blue), float(value)
                assert fields[field] == rgb, (prefix,mode,key,token)
                if key in opacity: assert fields[opacity[key]] == alpha, (prefix,mode,key,alpha)
                count += 1
    print(f"PASS   Matched {count} authoritative color and alpha tokens (with 7 approved soft_monolith light-fog dock tokens) and 8 named swatches")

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
# Check how the shared palettes are actually layered, in addition to the 183
# reference pairs. Foreground labels have a higher minimum than symbolic icons.
def composite(fg, bg, alpha):
    return sum(int(((fg >> k) & 255) * alpha + ((bg >> k) & 255) * (1 - alpha) + 0.5) << k
               for k in (16, 8, 0))

assert "let lensFill: Color = reduceTransparency ? .surfaceTint : .dockActiveHalo" in files["Dock.swift"]
assert "smoked" not in files["Dock.swift"] and "smoked" not in files["Styles.swift"]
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
    require(name+".opaqueLens",p["accentSignal"],p["accentSoftBg"])
    require(name+".opaqueInput",p["borderInput"],p["reduceTransparencyCardBg"],3)
    disabled_fg = 0x8C97AB if name.endswith("Dark") else 0x68707E
    disabled_hint = 0x7B8598 if name.endswith("Dark") else 0x767E8C
    require(name+".disabledInk", disabled_fg, p["bgCardEffective"], 4.5)
    require(name+".disabledHint", disabled_hint, p["bgCardEffective"], 3.8)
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
header = files["Styles.swift"].split("private struct HomeSettings:", 1)[1].split("private struct HomeMetadata:", 1)[0]
assert 'app.go(.settings)' in header and '.cxID("settings")' in header
assert "LayoBrandMark(height: 22)" in header and ".frame(width: 44, height: 44)" in header
assert ".glassEffect(.regular.interactive(!still), in: .circle)" in header
assert "ThemeBadge" not in files["Settings.swift"]
assert files["Tasks.swift"].count("HomeFeed(title:") == 2 and files["Portfolio.swift"].count("HomeFeed(title:") == 1
assert "HomeSyncButton(status:" in files["Styles.swift"] and ".task(id: app.linkBusy)" in files["Styles.swift"]
assert '.cxID("home.sync")' in files["PhoneSync.swift"]
assert all(".taskSectionAnchor(group," in files[name] for name in ["Tasks.swift", "TaskPage.swift"])
assert ".taskAnchor(.context)" in files["Tasks.swift"] and ".taskAnchor(.context)" in files["TaskPage.swift"]
assert ".pageMargins()" in files["TaskCard.swift"]
assert 'tabBarMinimizeBehavior' not in "".join(files.values())
assert not any(re.search(r'"[^"\n]*(?:LayoDS|v2\.[34]|Apple 智能|从思源创建)', x, re.I) for x in files.values())
for width in (320,360,375,390,402,430,440):
    inset = 16 if width <= 360 else 20
    orb = 48 if width <= 360 else 54
    assert (width - 2 * inset - 2 * orb - 16 - 8) / 3 >= 44, width
    assert width - 2 * (inset + 16) >= 5 * 44 + 6 or width <= 360
print("PASS   Brand vector, app icon, lifted 44pt network-L glass, unified native bars, anchored editors and 320–440pt touch budgets")
