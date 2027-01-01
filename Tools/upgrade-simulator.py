"""Only for a fresh ChaoXi-Test simulator on the public runner."""
from pathlib import Path
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import time
import uuid
from release_versions import RELEASES

root = Path(__file__).resolve().parents[1]
previous, current = RELEASES[-2:]
sources = [(previous, root/'Build/Previous', 'seed'), (current, root, 'upgrade')]
line = '            let archive = try LocalArchive.appData()'
fragment = (root/'Validation/Upgrade.swift.fragment').read_text('utf8')
for token, build in [('__PREVIOUS_BUILD__', previous[1]), ('__CURRENT_BUILD__', current[1])]:
    if fragment.count(token) != 1:
        raise SystemExit('Missing upgrade build assertion')
    fragment = fragment.replace(token, build)
for (version, build), source, stage in sources:
    project = (source/'ChaoXi.xcodeproj/project.pbxproj').read_text('utf8')
    sample = json.loads((source/'Resources/Preview.json').read_bytes())
    if (set(re.findall(r'CURRENT_PROJECT_VERSION = (\d+);', project)) != {build}
            or set(re.findall(r'MARKETING_VERSION = ([0-9.]+);', project)) != {version}
            or sample.get('source') != 'preview-only' or sample.get('complete') is not True
            or (source/'Core/AppStore.swift').read_text('utf8').count(line) != 1):
        raise SystemExit('Unexpected migration source: '+stage)
if sys.argv[1:] == ['--preflight']:
    print('PASS   Upgrade inputs', previous[1], current[1])
    sys.exit(0)

device, out = sys.argv[1], Path(sys.argv[2]).resolve()
bundle = 'com.chengslog.chaoxi'
storage = str(uuid.uuid4()).upper()
if (os.environ.get('GITHUB_ACTIONS') != 'true' or not out.is_relative_to(Path(os.environ['RUNNER_TEMP']).resolve())
        or str(uuid.UUID(device)).upper() != device.upper()):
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
            code = re.fullmatch(r'fixture\.\w+-keychain-status-(-?\d+)', status[0].name)
            print('Keychain OSStatus', stage, code[1] if code else 'unknown', flush=True)
            raise SystemExit('Missing upgrade evidence at '+stage+' (synthetic keychain write failed)')
        time.sleep(0.5)
    else:
        print('Fixture milestones:', stage, *[name for name in (
            'cache-saved', 'keychain-saved', 'sample-decoded', 'archive-opened', 'records-checked', 'archives-checked'
        ) if (marker.parent/('fixture.'+stage+'-'+name)).exists()], flush=True)
        raise SystemExit('Missing upgrade evidence at '+stage)
    for prior in ('seed', 'upgrade')[:('seed', 'upgrade', 'reopen').index(stage)]:
        if (marker.parent/('fixture.'+prior)).read_bytes() != b'ok':
            raise SystemExit('Missing previous checkpoint: '+prior)
    sim('terminate',bundle)
    print('PASS   Upgrade simulator '+stage,flush=True)

for (version,build),source,stage in sources:
    copy=out/('migration-'+build)
    copy.mkdir()
    for d in ['Core','App','Resources','ChaoXi.xcodeproj','Share']:
        if (source/d).is_dir():
            shutil.copytree(source/d,copy/d,ignore=shutil.ignore_patterns('xcuserdata', 'project.xcworkspace'))
    for f in ['Info.plist','Main.xcconfig','SIWC.entitlements']:
        if (source/f).is_file(): shutil.copyfile(source/f,copy/f)
    store=copy/'Core/AppStore.swift'
    swift=store.read_text('utf8')
    if swift.count(line) != 1:
        raise SystemExit('Missing upgrade hook: '+stage)
    swift=swift.replace(line,line+'''
            if test && ProcessInfo.processInfo.environment["UPGRADE_STAGE"] != nil {
                try checkUpgrade(archive, sample:sample, now:now)
            }''')
    store.write_text(swift+'\n'+fragment,encoding='utf8')
    # Both the shipped 52 app and its successor use Release. Enable only
    # the existing simulator fixture for the pinned predecessor.
    config = 'Release'
    current_flag = ' UPGRADE_CURRENT' if stage == 'upgrade' else ''
    flags = ['SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) DEBUG' + current_flag]
    # Only the two disposable upgrade apps need simulator-local entitlements
    # for the synthetic Keychain round trip. Never set a signing environment.
    print('BEGIN   compile.'+stage,flush=True)
    subprocess.run(['xcodebuild','-quiet','-project','ChaoXi.xcodeproj','-scheme','ChaoXi','-configuration',config,
                    '-sdk','iphonesimulator','-destination','platform=iOS Simulator,id='+device,
                    '-derivedDataPath',str(copy/'derived'),'CODE_SIGN_IDENTITY=-','DEVELOPMENT_TEAM=',
                    'PROVISIONING_PROFILE_SPECIFIER=',*flags,'build'],
                    cwd=copy,check=True)
    app=copy/f'derived/Build/Products/{config}-iphonesimulator/ChaoXi.app'
    info=plistlib.loads((app/'Info.plist').read_bytes())
    if ((info['CFBundleIdentifier'],info['CFBundleVersion'],info['CFBundleShortVersionString'])!=(bundle,build,version)
            or info['CFBundleSupportedPlatforms']!=['iPhoneSimulator'] or (app/'embedded.mobileprovision').exists()):
        raise SystemExit('Unexpected simulator build: '+stage)
    signing=subprocess.check_output(['codesign','-d','--verbose=2',str(app)],
                                    stderr=subprocess.STDOUT,text=True).splitlines()
    if 'Signature=adhoc' not in signing or any(line.startswith('Authority=') for line in signing):
        raise SystemExit('Expected simulator-local ad hoc identity: '+stage)
    print('PASS   Temporary simulator-only ad hoc identity',build,flush=True)
    print('BEGIN   migration.'+stage,flush=True)
    print('Install',bundle,version,build,flush=True)
    sim('install',str(app))
    launch(stage)
print('BEGIN   migration.reopen',flush=True)
launch('reopen')
print(f'PASS   Upgrade {previous[1]} to {current[1]} without uninstall: tasks, positions, records, cached image, drafts, outbox, paired keychain, recovery archives, soft_monolith theme, legacy dusk migration and dark mode')
print(f'PASS   Reopen {current[1]} with private conversation, text, card and image retained, empty foreground chat and explicit history restore')
