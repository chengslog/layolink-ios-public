"""Only for the fresh simulator created by check-mac.sh on a public runner."""
from pathlib import Path
import os
import plistlib
import shutil
import subprocess
import sys
import time
import uuid

root = Path(__file__).resolve().parents[1]
device, out = sys.argv[1], Path(sys.argv[2]).resolve()
bundle = 'com.chengslog.chaoxi'
storage = str(uuid.uuid4()).upper()
if os.environ.get('GITHUB_ACTIONS') != 'true' or not out.is_relative_to(Path(os.environ['RUNNER_TEMP']).resolve()):
    raise SystemExit('Requires runner scratch space and a disposable simulator')
if not any('ChaoXi-Test-' in line and device in line and '(Booted)' in line
           for line in subprocess.check_output(['xcrun','simctl','list','devices'],text=True).splitlines()):
    raise SystemExit('Expected the temporary simulator')
def sim(*args,env=None):
    return subprocess.check_output(['xcrun','simctl',args[0],device,*args[1:]],env=env,text=True).strip()

def launch(stage):
    sim('launch',bundle,'-ChaoXiScreens','-TestStorage',storage,
        env=dict(os.environ,SIMCTL_CHILD_UPGRADE_STAGE=stage))
    container = Path(sim('get_app_container',bundle,'data'))
    marker = container/'Library/Application Support/ChaoXi'/('fixture.'+stage)
    for _ in range(200):
        if marker.exists() and marker.read_bytes()==b'ok':
            break
        status = list(marker.parent.glob('fixture.'+stage+'-keychain-status-*'))
        if status:
            print('Fixture milestones:', sorted(p.name for p in marker.parent.glob('fixture.*')))
            raise SystemExit('Missing upgrade evidence at '+stage+' (synthetic keychain write failed)')
        time.sleep(0.5)
    else:
        print('Fixture milestones:', [p.name for p in marker.parent.glob('fixture.*')])
        raise SystemExit('Missing upgrade evidence at '+stage)
    sim('terminate',bundle)
    print('PASS   Upgrade simulator '+stage,flush=True)

for build,version,source,stage in [('50','0.9.13',root/'Build/Previous','seed'),('51','0.9.14',root,'upgrade')]:
    copy=out/('migration-'+build)
    copy.mkdir()
    for d in ['Core','App','Resources','ChaoXi.xcodeproj','Share']:
        if (source/d).is_dir(): shutil.copytree(source/d,copy/d)
    for f in ['Info.plist','Main.xcconfig','SIWC.entitlements']:
        if (source/f).is_file(): shutil.copyfile(source/f,copy/f)
    store=copy/'Core/AppStore.swift'
    swift=store.read_text('utf8')
    line='            let archive = try LocalArchive.appData()'
    assert swift.count(line)==1
    swift=swift.replace(line,line+'''
            if test && ProcessInfo.processInfo.environment["UPGRADE_STAGE"] != nil {
                try checkUpgrade(archive, sample:sample, now:now)
            }''')
    store.write_text(swift+'\n'+(root/'Validation/Upgrade.swift.fragment').read_text('utf8'),encoding='utf8')
    flags = ['SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) UPGRADE_CURRENT'] if stage=='upgrade' else []
    # Only the two disposable upgrade apps need simulator-local entitlements
    # for the synthetic Keychain round trip. Never set a signing environment.
    subprocess.run(['xcodebuild','-quiet','-project','ChaoXi.xcodeproj','-scheme','ChaoXi','-configuration','Debug',
                    '-sdk','iphonesimulator','-destination','platform=iOS Simulator,id='+device,
                    '-derivedDataPath',str(copy/'derived'),'CODE_SIGN_IDENTITY=-','DEVELOPMENT_TEAM=',
                    'PROVISIONING_PROFILE_SPECIFIER=',*flags,'build'],
                    cwd=copy,check=True)
    app=copy/'derived/Build/Products/Debug-iphonesimulator/ChaoXi.app'
    info=plistlib.loads((app/'Info.plist').read_bytes())
    assert (info['CFBundleIdentifier'],info['CFBundleVersion'],info['CFBundleShortVersionString'])==(bundle,build,version)
    assert info['CFBundleSupportedPlatforms']==['iPhoneSimulator']
    signing=subprocess.check_output(['codesign','-d','--verbose=2',str(app)],
                                    stderr=subprocess.STDOUT,text=True).splitlines()
    assert 'Signature=adhoc' in signing and not any(line.startswith('Authority=') for line in signing)
    print('PASS   Temporary simulator-only ad hoc identity',build,flush=True)
    print('Install',bundle,version,build,flush=True)
    sim('install',str(app))
    launch(stage)
launch('reopen')
print('PASS   Upgrade 50 to 51 without uninstall: tasks, positions, records, cached image, drafts, outbox, paired keychain, recovery archives, soft_monolith theme, legacy dusk migration and dark mode')
print('PASS   Reopen 51 with private conversation, text, card and image retained, empty foreground chat and explicit history restore')
