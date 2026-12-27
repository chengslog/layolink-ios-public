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
# These literals must not silently become action colors when a theme changes.
allowed = {
    "Dock.swift": {"3666ef"},  # fixed microphone / send blue across all themes
    "Styles.swift": {
        "6c83a8",  # invalid custom tag
        "ffbf24", "d33a45", "2263cd", "1b8a5a", "38d69d", "db334d", "ff6278", "b66518", "f5a54a", "ffecf0", "df873a", "727986",  # light/dark semantics
        "ffffff", "000000",  # dark/light border highlight and shadow
        "c9dcef", "fff3df", "fbf6ec", "fff9eb", "8caacc",  # dawn sky only
    },
    "Tasks.swift": {"f55656", "9a6119"},  # calendar, on hold
    "Charts.swift": {"db394b", "2565d9", "828995"},  # market directions and flat
    "Company.swift": {"1d9a78", "d96b27"},  # valuation bands
}
for name, text in files.items():
    literals = set(re.findall(r"0x([0-9a-f]{6})\b", text.lower()))
    assert literals == allowed.get(name, set()), (name, literals)
    assert not re.search(r"\.(?:blue|indigo|purple|cyan|teal|accentColor|systemBlue)\b", text), name
    assert not re.search(r"static let \w+\s*=\s*Color\.(?!white\b)", text), name
    if name != "TaskActions.swift":  # custom tag presets
        assert not re.search(r"#[0-9a-fA-F]{6}\b", text), name

for key, value in {"rise": "d33a45", "fall": "2263cd"}.items():
    assert f"static let {key} = Color(cx: 0x{value})" in files["Styles.swift"]
for key, light, dark in [
    ("success", "1b8a5a", "38d69d"),
    ("danger", "db334d", "ff6278"),
    ("warn", "b66518", "f5a54a"),
]:
    assert f"static var {key}: Color {{ adaptive(0x{light}, dark: 0x{dark}) }}" in files["Styles.swift"], key
assert "buy ? Color.rise : Color.fall" in files["JournalForms.swift"]
assert "Color(tag: tag.color)" in files["TaskCard.swift"]
assert "blue ? voiceBlue : Color.clear" in files["Dock.swift"]
assert 'control("waveform","连续语音",blue:true)' in files["Dock.swift"]
assert 'control("xmark","取消本次听写")' in files["Dock.swift"]
assert "Appearance.shared.select(option)" in files["Settings.swift"]
assert "app?.path.last?.isSettingsScreen == true" in files["ChaoXiApp.swift"]
assert ".preferredColorScheme(usesPreferredAppearance ? assistantAppearance.override : .light)" in files["ChaoXiApp.swift"]
assert not re.search(r"\.id\([^)]*(theme|Appearance)", "\n".join(files.values()), re.I)
print("PASS   Theme color inventory, retained financial, warning, voice and custom tag roles")

assets = root/"Resources/Assets.xcassets"
# Pinned original landscapes generated with Tools/scenes.cjs.
approved = {
    "forest": ("雾青山林", "146553", "12f1d6822cbd60e239752a56f9a6f47a26721257a11a0df9a0ba5609a80cffd9"),
    "sea": ("晴空海岸", "00668b", "7eb001f07027be2b26cd278c7d011ec74a88623038a4195cf1702998ae0e8bc8"),
    "sand": ("暖砂", "904b22", "c4272ac241562257c79db8a084d1f6040ac80298a5a338203af3541ffeb9b749"),
    "dusk": ("淡紫暮光", "70449e", "86a634d25deecc96de945418fb0c7a7ead96f64d1780be6777f68e1fc0cfb5dc"),
}
appearance = (root/"Core/Appearance.swift").read_text(encoding="utf8")
horizon = files["Styles.swift"].split("struct Horizon: View {", 1)[1].split("private var morningLight", 1)[0]
assert re.search(r"enum AppTheme:\s*String,[^{]+\{\s*case dawn, forest, sea, sand, dusk\s+var id:", appearance)
assert "let theme = Appearance.shared.theme" in horizon and "theme.darkPalette : theme.palette" in horizon
assert "if colorScheme != .dark {" in horizon
assert re.search(r"if theme == \.dawn \{\s*morningLight.*?\} else \{\s*"
                 r'Image\("Scene-" \+ theme\.rawValue\)\.resizable\(\)', horizon, re.S), "Scene lookup changed"
assert "static var sky: Color { adaptive(palette.action, dark: darkPalette.action) }" in files["Styles.swift"]
assert "static var action: Color { sky }" in files["Styles.swift"]
assert "static var palette: AppTheme.Palette { Appearance.shared.theme.palette }" in files["Styles.swift"]
assert "static var darkPalette: AppTheme.Palette { Appearance.shared.theme.darkPalette }" in files["Styles.swift"]
assert ".systemTeal" not in files["Styles.swift"]
assert "case .dawn:" in appearance and 'Palette("晨光", 0x4059a7,' in appearance
for key, dark_action in {"dawn": "7b9df8", "forest": "42cba8", "sea": "4bc0ee", "sand": "e69966", "dusk": "bd93f0"}.items():
    assert f"0x{dark_action}" in appearance, (key, dark_action)
assert {d.name for d in assets.glob("Scene-*.imageset")} == {f"Scene-{k}.imageset" for k in approved}
mismatches = []
for key, (name, button, digest) in approved.items():
    assert re.search(rf'case \.{key}:\s*return Palette\("{name}", 0x{button},', appearance), key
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
print("PASS   Reviewed PNG digests, Swift Scene lookup, labels and action colors")
icons = list(assets.glob("cx-*.imageset"))
assert (assets/"cx-sun.imageset").exists()
microphone = assets/"cx-MicFilled.imageset"
mic = json.loads((microphone/"Contents.json").read_bytes())
assert mic["properties"]["template-rendering-intent"] == "template"
assert mic["properties"]["preserves-vector-representation"]
assert 'control("mic","单次听写")' in files["Dock.swift"]
assert "meter.height(at:i,reducedMotion:reduceMotion)" in files["Dock.swift"]
for icon in icons:
    for entry in json.loads((icon/"Contents.json").read_bytes())["images"]:
        if "filename" in entry:
            ET.parse(icon/entry["filename"])
print(f"PASS   Four 1290x570 skies and {len(icons)} SVG icon sets")

# The original vector logo acts as the direct Settings entry on all three landing pages.
header = files["Styles.swift"].split("struct MainHeading: View {", 1)[1].split("struct Back: View", 1)[0]
assert files["Tasks.swift"].count("MainHeading(") == 2 and files["Portfolio.swift"].count("MainHeading(") == 1
assert 'Image("LayoLinkMark").renderingMode(.original).resizable().scaledToFit()' in header
assert 'app.go(.settings)' in header and '.cxID("settings")' in header and 'LayoLinkSignature' not in header
assert 'VStack(alignment: .leading' in header and 'Text(subtitle)' in header and '.isHeader' in header
assert 'homeScene(theme)' in horizon and horizon.count('Image("Scene-" + theme.rawValue)') == 2
assert 'shortcut("import18"' not in files["Tasks.swift"] and 'shortcut("gear18"' not in files["Tasks.swift"]
assert 'settings.advanced' not in files["Settings.swift"] and '高级选项' not in files["Settings.swift"]
brand = assets / "LayoLinkMark.imageset"
entry, = json.loads((brand/"Contents.json").read_text("utf8"))["images"]
drawing = brand / entry["filename"]
assert drawing.read_bytes() == (root/"Brand/LayoLink-Mark.svg").read_bytes()
assert ET.parse(drawing).getroot().get("viewBox") == "0 0 671 744"
print("PASS   Three home headers, original standalone SVG and themed scene overlays")

sync = files["PhoneSync.swift"].split("struct HomeSyncButton: View {", 1)[1].split("struct LinkSettings:", 1)[0]
assert "app.homeSyncStatus(showPoll:" in header and "HomeSyncButton(status:" in header
assert "ViewThatFits(in: .horizontal)" in header and ".task(id: app.linkBusy)" in header
assert '.cxID("home.sync")' in sync and "app.go(.transfer)" in sync and ".hitArea()" in sync
assert "status.title(on: app.day)" in sync and ".accessibilityLabel(" in sync
assert not any(token in sync for token in ("linkMessage", "linkToken", "linkConflicts", "workspace.", "syncLink("))
markers = set(re.findall(r'return \("([^"]+)", \.', sync))
assert markers and all((assets/f"cx-{name}.imageset").exists() for name in markers)
assert "static let defaultValue = PageSpacing.standardMargin" in files["Styles.swift"]
print("PASS   Home sync status, icon assets, accessible shortcut and shared margins")

lead = files["Styles.swift"].split("struct HomeLeadGroup<", 1)[1].split("struct MainHeading:", 1)[0]
assert "PageSpacing.HomeHeading.separation" in lead and "HomeGroup(" in lead
assert ".background(" not in lead and ".overlay(" not in lead and ".padding(.horizontal" not in header
assert ".pageMargins()" in files["TaskCard.swift"] and "taskAnchor(.section," in files["TaskPage.swift"]
assert all(".taskSectionAnchor(group," in files[name] for name in ["Tasks.swift", "TaskPage.swift"])
assert ".taskAnchor(.context)" in files["Tasks.swift"] and ".taskAnchor(.context)" in files["TaskPage.swift"]
print("PASS   Standalone headings, shared margins and measured editor anchors")

# Conservative character advance estimate. Verify actual text and hit targets in the simulator.
for width in (430, 393, 390, 375, 360, 320):
    margin = 18 if width >= 390 else 16 if width > 360 else 12
    content = width - 2 * (margin + 14)
    for scale in (1, 1.21, 1.46 * 1.10):
        # Allow the full date and the longest receipt to occupy separate lines on small screens.
        mark = 36 if width <= 360 else 40 if scale > 1.21 else 47
        title_space = width - 2 * margin - mark - 16
        date_width = 11 * 13 * scale
        receipt_width = 14 + 4 + 11 * 12 * scale
        assert max(date_width, receipt_width) <= title_space
        if width == 430 and scale == 1:
            assert date_width + 12 + receipt_width <= title_space
        assert 20 + 37 + 24 + 4 * 14 * scale + 19 + 4 <= content
        assert 30 + 10 + 2 * 14 * scale + 15 + 14 + 4 * 13 * scale + 13 <= content
        assert (width - 32 - 68 - 8) / 3 >= 44
print("PASS   Width budgets at 430/393/390/375/360/320 pt through 1.606x (estimates only)")
