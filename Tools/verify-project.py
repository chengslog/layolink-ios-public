"""Inspect plutil's JSON export independently of the project generator."""
import json
from pathlib import Path
import re
import struct
import sys
import xml.etree.ElementTree as ET
from release_versions import VERSION, BUILD

root = Path(__file__).resolve().parents[1]


def require(ok, why):
    if not ok:
        raise SystemExit("FAIL   " + why)


def check(file):
    data = json.loads(Path(file).read_bytes())
    ids = data["objects"]
    project = ids[data["rootObject"]]
    require(project["isa"] == "PBXProject", "Missing PBXProject")
    targets = {ids[i]["name"]: i for i in project["targets"]}
    require(set(targets) == {"ChaoXi", "ChaoXiUITests", "StudioShare"}, "Unexpected targets")
    files = {}

    def walk(uid, directory):
        group = ids[uid]
        require(group["isa"] == "PBXGroup", "Unsupported group")
        parent = directory / group.get("path", "")
        for item in group["children"]:
            desc = ids[item]
            if desc["isa"] == "PBXGroup":
                walk(item, parent)
            elif desc["sourceTree"] == "<group>":
                resolved = (parent / desc["path"]).resolve()
                require(resolved.exists() and root in resolved.parents, "Missing input or escaped path")
                files[item] = resolved.relative_to(root).as_posix()
            else:
                require(desc["sourceTree"] == "BUILT_PRODUCTS_DIR", "Unexpected file reference")

    walk(project["mainGroup"], root)

    def configs(el):
        settings = ids[el["buildConfigurationList"]]
        result = {ids[x]["name"]: ids[x]["buildSettings"] for x in settings["buildConfigurations"]}
        require(set(result) == {"Debug", "Release"}, "Build settings missing")
        if el == project:
            require(result["Release"].get("SWIFT_OPTIMIZATION_LEVEL") == "-O"
                    and result["Release"].get("DEBUG_INFORMATION_FORMAT") == "dwarf-with-dsym"
                    and "DEBUG" not in result["Release"].get("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "")
                    and result["Debug"].get("SWIFT_OPTIMIZATION_LEVEL") == "-Onone",
                    "Unexpected device optimization, symbols or compilation conditions")
        return list(result.values())

    for settings in configs(project):
        require(settings["SDKROOT"] == "iphoneos" and settings["IPHONEOS_DEPLOYMENT_TARGET"] == "17.0",
                "Wrong device family or deployment target")
    for name, uid in targets.items():
        t = ids[uid]
        sharing = name == "StudioShare"
        production = name == "ChaoXi"
        require(t["isa"] == "PBXNativeTarget", "Native target required")
        require(t["productType"] == "com.apple.product-type." +
                ("application" if production else "app-extension" if sharing else "bundle.ui-testing"), "Wrong target type")
        require(ids[t["productReference"]]["path"] == name + (".app" if production else ".appex" if sharing else ".xctest"),
                "Wrong output product")
        for settings in configs(t):
            require(settings["GENERATE_INFOPLIST_FILE"] == "YES" and settings["TARGETED_DEVICE_FAMILY"] == "1",
                    "Missing app configuration")
            if production:
                require(settings["ASSETCATALOG_COMPILER_APPICON_NAME"] == "AppIcon" and
                        settings["INFOPLIST_KEY_CFBundleDisplayName"] == "叠应" and
                        str(settings["CURRENT_PROJECT_VERSION"]) == BUILD and settings["MARKETING_VERSION"] == VERSION and
                        settings["PRODUCT_BUNDLE_IDENTIFIER"] == "com.chengslog.chaoxi" and
                        settings["INFOPLIST_FILE"] == "Info.plist", "App identity")
                import plistlib
                info = plistlib.loads((root / "Info.plist").read_bytes())
                require(info.get("CFBundleName") == "叠应", "Incorrect application name")
                for field in ["NSFaceIDUsageDescription", "NSMicrophoneUsageDescription",
                              "NSSpeechRecognitionUsageDescription"]:
                    require(len(info.get(field, "")) > 5,"Missing usage description for " + field)
                require(not info.get("CFBundleURLTypes"),"Removed draft URL route must remain disabled")
                require("sidestore" in info["LSApplicationQueriesSchemes"], "Missing SideStore lookup")
            elif sharing:
                require(settings["APPLICATION_EXTENSION_API_ONLY"] == "YES" and
                        settings["PRODUCT_BUNDLE_IDENTIFIER"] == "com.chengslog.chaoxi.studio-share" and
                        settings["INFOPLIST_FILE"] == "Share/Info.plist", "Share extension identity")
            else:
                require(settings["TEST_TARGET_NAME"] == "ChaoXi", "UI test host")
        expected = ("App", "Core") if production else ("UITests",)
        src = sorted(f.relative_to(root).as_posix() for folder in expected for f in (root/folder).glob("*.swift"))
        if sharing:
            src = ["Core/ShareInbox.swift", "Share/ShareController.swift"]
        resources = ["Resources/Assets.xcassets", "Resources/Notices.txt", "Resources/Preview.json"] if production else []
        expected_phases = {"PBXSourcesBuildPhase": src, "PBXResourcesBuildPhase": resources,
                           "PBXFrameworksBuildPhase": []}
        if production:
            expected_phases["PBXCopyFilesBuildPhase"] = ["StudioShare.appex"]
            require(len(t["dependencies"]) == 1 and ids[t["dependencies"][0]]["target"] == targets["StudioShare"],
                    "Missing extension target dependency")
        require(len(t["buildPhases"]) == len(expected_phases), "Unexpected build phase")
        for p in t["buildPhases"]:
            phase = ids[p]
            if phase["isa"] == "PBXCopyFilesBuildPhase":
                require(str(phase["dstSubfolderSpec"]) == "13","Extension must go into PlugIns")
                actual = [ids[ids[b]["fileRef"]]["path"] for b in phase["files"]]
            else:
                actual = sorted(files[ids[b]["fileRef"]] for b in phase["files"])
            require(actual == expected_phases.pop(phase["isa"]), "Incorrect " + name + " " + phase["isa"])
        require(not expected_phases, "Missing build phase")
        if not production and not sharing:
            require(len(t["dependencies"]) == 1, "Missing app dependency")
            dep = ids[t["dependencies"][0]]
            require(dep["target"] == targets["ChaoXi"] == ids[dep["targetProxy"]]["remoteGlobalIDString"],
                    "Test target dependency")
        print(f"PASS   {name} includes {len(src)} Swift files and {len(resources)} resources")
    import plistlib
    share_info = plistlib.loads((root / "Share/Info.plist").read_bytes())["NSExtension"]
    require(share_info["NSExtensionPointIdentifier"] == "com.apple.share-services"
            and share_info["NSExtensionPrincipalClass"] == "$(PRODUCT_MODULE_NAME).ShareController",
            "Share extension entry point")
    for name, target in targets.items():
        for key in ids[ids[target]["buildConfigurationList"]]["buildConfigurations"]:
            config = ids[key]
            settings = config["buildSettings"]
            if name == "ChaoXi":
                require(files[config["baseConfigurationReference"]] == "Main.xcconfig"
                        and "CODE_SIGN_ENTITLEMENTS" not in settings, "App must inherit local signing configuration")
            else:
                require("baseConfigurationReference" not in config, "App signing settings leaked to another target")
                if name == "StudioShare":
                    require(settings["CODE_SIGN_ENTITLEMENTS"] == "Share/Inbox.entitlements", "Share entitlements")
    config = (root/"Main.xcconfig").read_text(encoding="utf8")
    require('CODE_SIGN_ENTITLEMENTS = Share/Inbox.entitlements\n#include? "Build/SIWC/Native.xcconfig"' in config,
            "Optional SIWC override must follow app defaults")
    for path in ["Share/Inbox.entitlements","SIWC.entitlements"]:
        allowed = plistlib.loads((root / path).read_bytes())
        require(allowed["com.apple.security.application-groups"] == ["group.com.chengslog.chaoxi.studio"],
                "Shared container entitlement")
        domains = allowed.get("com.apple.developer.associated-domains", [])
        require(domains == (["applinks:$(SIWC_HOST)", "webcredentials:$(SIWC_HOST)"] if path == "SIWC.entitlements" else []),
                "Unexpected associated domains")
    for i, obj in ids.items():
        require(re.fullmatch("[A-F0-9]{24}", i), "Malformed project ID")
        require(obj["isa"] not in {"PBXShellScriptBuildPhase", "XCRemoteSwiftPackageReference"},
                "Unexpected external build dependency")
    scheme = ET.parse(root/"ChaoXi.xcodeproj"/"xcshareddata"/"xcschemes"/"ChaoXi.xcscheme")
    for build in scheme.findall(".//BuildableReference"):
        require(build.get("BlueprintIdentifier") == targets[build.get("BlueprintName")], "Scheme target")
        require(build.get("ReferencedContainer") == "container:ChaoXi.xcodeproj", "Scheme container")
    for path, name in [("LaunchAction", "ChaoXi"), ("TestAction", "ChaoXiUITests")]:
        require(scheme.find(path+"//BuildableReference").get("BlueprintName") == name, "Incorrect " + path)
    appicon = root/"Resources"/"Assets.xcassets"/"AppIcon.appiconset"
    spec = json.loads((appicon/"Contents.json").read_bytes())["images"][0]
    require(spec["filename"] == "LayoLink.png", "Wrong icon reference")
    png = (appicon / spec["filename"]).read_bytes()
    mark = appicon.parent / "LayoLinkSignature.imageset"
    require((mark / "LayoLinkSignature.svg").is_file(), "Missing original LayoLink signature")
    heading = appicon.parent / "LayoLinkMark.imageset"
    require((heading / "LayoLinkMark.svg").read_bytes() == (root / "Brand/LayoLink-Mark.svg").read_bytes(),
            "Home title requires the original standalone LayoLink artwork")
    require(spec["platform"] == "ios" and png[:8] == b"\x89PNG\r\n\x1a\n"
            and struct.unpack(">IIBB", png[16:26]) == (1024, 1024, 8, 2), "App icon must be opaque RGB")
    for path in ("Resources/Preview.json", "Validation/Update.json"):
        source = json.loads((root/path).read_bytes())
        require(source["source"] == "preview-only" and source["complete"] is True, "Requires demo data")
    print("PASS   Shared scheme, UI test dependency, build settings, sample resources and opaque 1024px RGB icon")


if __name__ == "__main__":
    check(sys.argv[1])
