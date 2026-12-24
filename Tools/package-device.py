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
    arch = subprocess.check_output(['xcrun','lipo','-archs',str(app/'ChaoXi')], text=True).strip()
    require(arch == 'arm64', 'Unexpected architecture: ' + arch)
    print('Device', info['CFBundleIdentifier'],info.get('CFBundleShortVersionString'),info.get('CFBundleVersion'), arch)
    with zipfile.ZipFile(output,'x',zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for source in sorted(app.rglob('*')):
            require(not source.is_symlink(), 'Unexpected symbolic link')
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
        mode = z.getinfo('Payload/ChaoXi.app/ChaoXi').external_attr >> 16
        require(bool(mode & stat.S_IXUSR),'Executable permission lost')
    print('PASS   Unsigned device package verified. Local device signing still required.')

if __name__=='__main__':
    package(Path(sys.argv[1]), Path(sys.argv[2]))
