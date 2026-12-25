"""Test validation helpers using synthetic inventories and test logs. This launches no simulator."""
import json
import re
import runpy
from pathlib import Path
import subprocess
import sys
import tempfile
from simulator import choose
from release_versions import VERSION, BUILD, RELEASES, validate

base = Path(__file__).resolve().parent
prefix = 'com.apple.CoreSimulator.SimDeviceType.'
phone = prefix + 'iPhone-16-Pro'
pad = prefix + 'iPad-Pro-11-inch-M4'
runtime = 'com.apple.CoreSimulator.SimRuntime.iOS-26-0'
old = 'com.apple.CoreSimulator.SimRuntime.iOS-16-4'
data = {
    'devicetypes': [{'identifier': i} for i in (phone, pad)],
    'runtimes': [
        {'identifier': 'com.apple.CoreSimulator.SimRuntime.iOS-27-0', 'version': '27.0', 'isAvailable': False},
        {'identifier': old, 'version': '16.4', 'isAvailable': True},
        {'identifier': runtime, 'version': '26.0', 'isAvailable': True}],
    'devices': {runtime: [{'deviceTypeIdentifier': i, 'isAvailable': True} for i in (phone, pad)]}
}


def require(result):
    if not result:
        raise SystemExit("Helper self-check failed.")


require(RELEASES[:2] == (("0.9.1", "38"), ("0.9.2", "39")))
require(validate(RELEASES[:2] + (("0.10.0", "40"),)) == ("0.10.0", "40"))
for candidate in [("0.9.2", "40"), ("0.9.1", "40"), ("0.9.3", "39"), ("1.0.0", "38"),
                  ("0.9.03", "40"), ("0.10", "40"), ("1.0.0", "040"), ("1.0.0", "4294967296")]:
    try:
        validate(RELEASES[:2] + (candidate,))
    except ValueError:
        continue
    raise SystemExit("Invalid stable release accepted: " + str(candidate))
print("PASS   Stable releases increase both semantic version and build, including 38 -> 39")

check_identity = runpy.run_path(str(base / 'package-device.py'))['check_identity']
identity = dict(CFBundleIdentifier='com.chengslog.chaoxi', CFBundleDisplayName='叠应',
                CFBundleName='ChaoXi', CFBundleExecutable='ChaoXi',
                CFBundleShortVersionString=VERSION, CFBundleVersion=BUILD,
                CFBundleSupportedPlatforms=['iPhoneOS'])
check_identity(identity)
check_identity(dict(identity, CFBundleName='叠应'))
for field, wrong in [
        ('CFBundleDisplayName', None), ('CFBundleDisplayName', 'ChaoXi'),
        ('CFBundleDisplayName', 'Wrong'), ('CFBundleName', 'Wrong'),
        ('CFBundleName', None), ('CFBundleIdentifier', 'com.example.wrong'),
        ('CFBundleExecutable', 'Other'), ('CFBundleVersion', '29'),
        ('CFBundleVersion', RELEASES[-2][1]), ('CFBundleShortVersionString', RELEASES[-2][0]),
        ('CFBundleShortVersionString', '0.9.0'), ('CFBundleSupportedPlatforms', ['iPhoneSimulator'])]:
    invalid = identity.copy()
    if wrong is None:
        del invalid[field]
    else:
        invalid[field] = wrong
    try:
        check_identity(invalid)
    except SystemExit:
        pass
    else:
        raise SystemExit('Accepted an invalid device build: ' + field)
print('PASS   Distinct display and short names, 2 accepted and 12 rejected device identities')


check_extension = runpy.run_path(str(base / 'package-device.py'))['check_extension']
share = dict(CFBundleIdentifier='com.chengslog.chaoxi.studio-share',CFBundleExecutable='StudioShare',
             CFBundlePackageType='XPC!',CFBundleSupportedPlatforms=['iPhoneOS'],CFBundleVersion=BUILD,
             CFBundleShortVersionString=VERSION,NSExtension=dict(NSExtensionPointIdentifier='com.apple.share-services',
             NSExtensionPrincipalClass='StudioShare.ShareController'))
check_extension(share)
for field in share:
    try:
        check_extension({k:v for k,v in share.items() if k != field})
    except SystemExit:
        continue
    raise SystemExit("Missing field accepted in extension: " + field)
print("PASS   Share identity and seven missing-field cases")
check_rights = runpy.run_path(str(base / "package-device.py"))["check_rights"]
team = "SYNTHETIC1"
group = "com.apple.security.application-groups"
domain = "com.apple.developer.associated-domains"
rights = {"com.apple.developer.team-identifier":team, group:["group.com.chengslog.chaoxi.studio"],
          "application-identifier":team+"."+share["CFBundleIdentifier"]}
require(check_rights(share,rights,team) == team)
app_info = dict(identity,SIWCClientID="test",SIWCCallback="https://example.org/auth")
app_rights = {**rights,"application-identifier":team+"."+identity["CFBundleIdentifier"],
              domain:["applinks:example.org","webcredentials:example.org"]}
require(check_rights(app_info,app_rights) == team)
for info,config,owner in [(share,rights,"WRONG"),(share,{**rights,group:[]},team),
                          (share,{**rights,domain:["applinks:example.org"]},team),
                          (app_info,{**app_rights,domain:[]},team),(app_info,rights,team)]:
    try:
        check_rights(info,config,owner)
    except SystemExit:
        continue
    raise SystemExit("Unsafe signed entitlement set accepted")
print("PASS   Two synthetic entitlement sets accepted, five invalid sets blocked")
require(choose(data) == (phone, runtime))
data['devices'] = {}
data['runtimes'][-1]['supportedDeviceTypes'] = data['devicetypes']
require(choose(data) == (phone, runtime))
data['runtimes'][-1]['isAvailable'] = False
try:
    choose(data)
except ValueError:
    pass
else:
    raise SystemExit("The helper selected an unavailable runtime.")
with tempfile.TemporaryDirectory(prefix='ChaoXi-ResultTest-') as test:
    root = Path(test)

    def result_ok():
        run = subprocess.run([sys.executable, '-B', str(base / 'check-results.py'), test],
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        return run.returncode == 0

    total = sum(len(re.findall(r'\bfunc\s+test\w+\s*\(', p.read_text(encoding='utf8')))
                for p in (base.parent/'UITests').glob('*.swift'))
    for passed, failed, skipped, expected in [(total, 0, 0, True), (total-1, 0, 0, False),
            (total-1, 1, 0, False), (total, 0, 1, False), (0, 0, 0, False)]:
        (root / 'tests.json').write_text(json.dumps({'passedTests': passed, 'failedTests': failed,
                                                     'skippedTests': skipped}), encoding='utf8')
        require(result_ok() == expected)
    (root / 'tests.json').write_text('', encoding='utf8')
    (root / 'simulator.log').write_text(f'Executed {total} tests, with 0 failures\n** TEST SUCCEEDED **', encoding='utf8')
    require(result_ok())
    (root / 'simulator.log').write_text('** TEST SUCCEEDED **', encoding='utf8')
    require(not result_ok())
print('PASS   Helper self-checks with synthetic input only. No simulator was launched.')
