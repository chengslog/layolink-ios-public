"""Create and read back an unsigned device archive. Never sign, install or publish."""
import plistlib
from pathlib import Path
import stat
import subprocess
import sys
import zipfile
from release_versions import VERSION, BUILD

def require(ok, reason):
    if not ok:
        raise SystemExit(reason)

def check_identity(info):
    # Xcode may generate the short bundle name from PRODUCT_NAME. The home screen
    # uses CFBundleDisplayName. Do not change the product, executable or data ID.
    display = info.get('CFBundleDisplayName')
    short = info.get('CFBundleName')
    require(info.get('CFBundleIdentifier') == 'com.chengslog.chaoxi', 'Bundle identifier mismatch')
    require(display == '叠应', f'Unexpected CFBundleDisplayName: {display!r}')
    require(short in ('ChaoXi', '叠应'), f'Unexpected CFBundleName: {short!r}')
    require(info.get('CFBundleExecutable') == 'ChaoXi', 'Missing executable')
    require(info.get('CFBundleShortVersionString') == VERSION and info.get('CFBundleVersion') == BUILD,
            'Unexpected build version')
    require(info.get('CFBundleSupportedPlatforms') == ['iPhoneOS'], 'Not a device build')

def check_extension(info):
    require(info.get("CFBundleIdentifier") == "com.chengslog.chaoxi.studio-share"
            and info.get("CFBundleExecutable") == "StudioShare"
            and info.get("CFBundlePackageType") == "XPC!"
            and info.get("CFBundleSupportedPlatforms") == ["iPhoneOS"]
            and info.get("CFBundleVersion") == BUILD and info.get("CFBundleShortVersionString") == VERSION,
            "Wrong extension identity, target platform or version")
    ext = info.get("NSExtension", {})
    require(ext.get("NSExtensionPointIdentifier") == "com.apple.share-services"
            and ext.get("NSExtensionPrincipalClass") == "StudioShare.ShareController", "Invalid share entry point")

def check_rights(info, rights, team=None):
    from urllib.parse import urlsplit
    bundle = info["CFBundleIdentifier"]
    owner = rights.get("com.apple.developer.team-identifier")
    require(owner and (team is None or owner == team), "Signing team mismatch")
    require(rights.get("application-identifier") == owner + "." + bundle, "App identifier mismatch")
    require(rights.get("com.apple.security.application-groups") == ["group.com.chengslog.chaoxi.studio"],
            "Missing or unexpected shared group")
    domains = rights.get("com.apple.developer.associated-domains", [])
    if bundle == "com.chengslog.chaoxi" and (info.get("SIWCClientID") or info.get("SIWCCallback")):
        url = urlsplit(info.get("SIWCCallback",""))
        require(url.scheme == "https" and url.hostname and url.path and info.get("SIWCClientID"),
                "Incomplete native callback")
        require(sorted(domains) == ["applinks:"+url.hostname, "webcredentials:"+url.hostname],
                "Signed domains do not match callback")
    else:
        require(not domains, "Unexpected associated domains")
    return owner

def verify_signed(app):
    share = app / "PlugIns/StudioShare.appex"
    require(list(app.rglob("*.appex")) == [share] and not share.is_symlink(), "Expected only StudioShare")
    team = None
    for bundle, validate in [(app,check_identity),(share,check_extension)]:
        info = plistlib.loads((bundle/"Info.plist").read_bytes())
        validate(info)
        binary = bundle / info["CFBundleExecutable"]
        require(subprocess.check_output(["xcrun","lipo","-archs",str(binary)],text=True).strip() == "arm64",
                "Unexpected architecture")
        subprocess.run(["codesign","--verify","--strict",str(bundle)],check=True)
        rights = plistlib.loads(subprocess.check_output(["codesign","-d","--entitlements","-",
                                                         str(bundle)],stderr=subprocess.DEVNULL))
        team = check_rights(info,rights,team)
    print("PASS   Local signatures, nested app ID, team, shared group and associated domains")

def package(app, output):
    require(app.is_dir() and app.name == 'ChaoXi.app' and not output.exists(), 'Invalid input or output')
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    print('CFBundleDisplayName', repr(info.get('CFBundleDisplayName')),
          'CFBundleName', repr(info.get('CFBundleName')), flush=True)
    check_identity(info)
    primary = info.get('CFBundleIcons', {}).get('CFBundlePrimaryIcon', {})
    require(primary.get('CFBundleIconName') == 'AppIcon', 'App icon missing from the device bundle')
    icons = primary.get('CFBundleIconFiles', [])
    require(icons and any(p.stat().st_size > 0 for name in icons for p in app.glob(name + '*.png')),
            'Missing compiled home screen icon')
    print('Brand', info['CFBundleDisplayName'], primary['CFBundleIconName'])
    require(all(info.get(k) for k in ('NSFaceIDUsageDescription','NSMicrophoneUsageDescription',
                         'NSSpeechRecognitionUsageDescription')), 'Missing usage description')
    require(not (app/'embedded.mobileprovision').exists() and not (app/'_CodeSignature').exists(), 'Unexpected signature')
    share = app / "PlugIns/StudioShare.appex"
    require(list(app.rglob("*.appex")) == [share] and not share.is_symlink(), "Expected only StudioShare")
    check_extension(plistlib.loads((share / "Info.plist").read_bytes()))
    require(not (share/"embedded.mobileprovision").exists() and not (share/"_CodeSignature").exists(),
            "Unexpected extension signature")
    for binary in [app/"ChaoXi",share/"StudioShare"]:
        require(subprocess.check_output(["xcrun","lipo","-archs",str(binary)],text=True).strip() == "arm64",
                "Unexpected architecture")
        load = subprocess.check_output(["xcrun","otool","-l",str(binary)],text=True)
        require("LC_CODE_SIGNATURE" not in load, "Unexpected embedded signature in unsigned package")
    arch = "arm64"
    print('Device', info['CFBundleIdentifier'],info.get('CFBundleShortVersionString'),info.get('CFBundleVersion'), arch)
    with zipfile.ZipFile(output,'x',zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for source in sorted(app.rglob('*')):
            require(not source.is_symlink(), 'Unexpected symbolic link')
            # The free-signing IPA does not require a second App ID or a shared container.
            if share in source.parents:
                continue
            if source.is_file():
                require(source.name not in ('_CodeSignature','embedded.mobileprovision') and
                        '_CodeSignature' not in source.relative_to(app).parts and
                        source.suffix.lower() not in {'.p8','.p12','.pem','.key','.mobileprovision','.provisionprofile'},
                        'Unexpected signing material in package')
                z.write(source,'Payload/ChaoXi.app/' + source.relative_to(app).as_posix())
    with zipfile.ZipFile(output) as z:
        require(z.testzip() is None, 'Archive failed its integrity check')
        for name in ('ChaoXi','Info.plist','Assets.car','Preview.json','Notices.txt'):
            require(z.getinfo('Payload/ChaoXi.app/'+name).file_size > 0, 'Missing '+name)
        check_identity(plistlib.loads(z.read('Payload/ChaoXi.app/Info.plist')))
        require(not any('/PlugIns/' in n or n.endswith('.entitlements') for n in z.namelist()),
                "Unexpected capability or extension in free-signing archive")
        binary = z.read("Payload/ChaoXi.app/ChaoXi")
        require(b"dynamic_agent_client" in binary and b"synthetic_client" not in binary
                and b"SIWCLocalTest" not in binary, "Expected device registration without simulator fixtures")
        require(not any(info.get(k) for k in ("SIWCLocalTest","SIWCClientID","SIWCCallback")),
                "Unexpected configuration for the public loopback client")
        mode = z.getinfo('Payload/ChaoXi.app/ChaoXi').external_attr >> 16
        require(bool(mode & stat.S_IXUSR),'Executable permission lost')
    print('PASS   Unsigned device package verified. Local device signing still required.')

if __name__=='__main__':
    if sys.argv[1] == "--verify-signed":
        verify_signed(Path(sys.argv[2]))
    else:
        package(Path(sys.argv[1]), Path(sys.argv[2]))
