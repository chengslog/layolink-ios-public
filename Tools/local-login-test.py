"""Build a disposable local-client project. Do not change the normal application target."""
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import zipfile

root = Path(__file__).resolve().parents[1]
bundle = 'org.layolinklab.personal208dd71d'
name = '叠应登录测试'


def require(value, reason):
    if not value:
        raise SystemExit(reason)


def prepare(out):
    out.mkdir(exist_ok=False)
    for folder in ['Core','App','UITests','Resources','Share']:
        shutil.copytree(root/folder,out/folder)
    (out/'Tools').mkdir()
    for tool in ['project.py','release_versions.py']:
        shutil.copy(root/'Tools'/tool,out/'Tools'/tool)
    require('static let defaultAddress = ""' in (out/'Core/LinkSync.swift').read_text('utf8'),'Check public sync defaults')
    info=plistlib.loads((root/'Info.plist').read_bytes())
    for k in ['CFBundleURLTypes','LSApplicationQueriesSchemes','SIWCClientID','SIWCCallback']:
        info.pop(k)
    info.update(SIWCLocalTest=True,CFBundleName=name)
    (out/'Info.plist').write_bytes(plistlib.dumps(info))
    (out/'Main.xcconfig').write_text('// No production capabilities.\n')
    (out/'Share/Inbox.entitlements').write_bytes(plistlib.dumps({}))
    app=out/'App/Device.swift'
    before,marker,_=app.read_text('utf8').partition('struct ShareAssistantIntent: AppIntent')
    require(marker,'Review shortcuts before adapting this test build')
    app.write_bytes(before.encode())
    tests=out/'UITests/ChaoXiUITests.swift'
    ui=tests.read_text('utf8')
    marker='    @MainActor func testStudioUnsignedBuildExplainsMissingLogin() {'
    require(ui.count(marker)==1,'Review test fixture insertion')
    fixture=(root/'Validation/LoginEntry.swift.fragment').read_text('utf8')
    tests.write_bytes(ui.replace(marker,fixture+marker).encode())
    subprocess.run([sys.executable,'-B',str(out/'Tools/project.py')],cwd=out,check=True)
    project=out/'ChaoXi.xcodeproj/project.pbxproj'
    s=project.read_text('utf8')
    require(s.count('com.chengslog.chaoxi')==6 and s.count('CFBundleDisplayName = "叠应"')==2,'Check product IDs')
    s=s.replace('com.chengslog.chaoxi',bundle).replace('CFBundleDisplayName = "叠应"','CFBundleDisplayName = "'+name+'"')
    for key in ['share-copy','share-dependency']:
        uid=hashlib.sha256(('ChaoXi:'+key).encode()).hexdigest().upper()[:24]
        entry='\t\t\t\t'+uid+',\n'
        require(s.count(entry)==1,'Check share extension dependency')
        s=s.replace(entry,'')
    project.write_bytes(s.encode())


def package(app,out):
    info=plistlib.loads((app/'Info.plist').read_bytes())
    # Generated Info.plist uses PRODUCT_NAME (ChaoXi) as the short name.
    # Normalize only this field in the unsigned isolated product before archiving it.
    require(not (app/'_CodeSignature').exists() and not (app/'embedded.mobileprovision').exists()
            and info.get('CFBundleIdentifier')==bundle and info.get('CFBundleDisplayName')==name
            and info.get('SIWCLocalTest') is True,'Check the unsigned test target and local-client flag')
    if info['CFBundleName']=='ChaoXi':
        info['CFBundleName']=name
        (app/'Info.plist').write_bytes(plistlib.dumps(info,fmt=plistlib.FMT_BINARY))
        info=plistlib.loads((app/'Info.plist').read_bytes())
    require(info['CFBundleIdentifier']==bundle and info['CFBundleDisplayName']==name and
            info['CFBundleName']==name and info['SIWCLocalTest'] is True and info['CFBundleSupportedPlatforms']==['iPhoneOS']
            and info['DTSDKName'].startswith('iphoneos26.') and info['CFBundleExecutable']=='ChaoXi',
            'Expected the isolated device client')
    require(not any(k in info for k in ['SIWCClientID','SIWCCallback','CFBundleURLTypes','LSApplicationQueriesSchemes']),
            'Unexpected production integration')
    require(json.loads((app/'Preview.json').read_bytes())['source']=='preview-only','Synthetic preview required')
    binary=app/'ChaoXi'
    require(subprocess.check_output(['xcrun','lipo','-archs',binary],text=True).strip()=='arm64','Expected arm64')
    require('LC_CODE_SIGNATURE' not in subprocess.check_output(['xcrun','otool','-l',binary],text=True),'Unexpected signature')
    require(b'dynamic_agent_client' in binary.read_bytes(),'Missing local login implementation')
    with zipfile.ZipFile(out,'x',zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(app.rglob('*')):
            require(not path.is_symlink() and path.name not in ['_CodeSignature','PlugIns','embedded.mobileprovision']
                    and path.suffix not in ['.p8','.p12','.key','.pem','.mobileprovision','.appex','.entitlements'],
                    'Unexpected link, extension or signing file')
            if path.is_file():
                archive.write(path,'Payload/ChaoXi.app/'+path.relative_to(app).as_posix())
    with zipfile.ZipFile(out) as archive:
        require(archive.testzip() is None and archive.getinfo('Payload/ChaoXi.app/ChaoXi').external_attr>>16 & 0o100,
                'Archive integrity or executable permissions failed')
        for file in ['Info.plist','Assets.car','Notices.txt','Preview.json']:
            require(archive.getinfo('Payload/ChaoXi.app/'+file).file_size>0,'Missing resource')
    require(out.stat().st_size<=20*1024*1024,'Artifact exceeds test budget')
    print('PASS   Isolated local test only, unsigned arm64, no extension, SHA256',hashlib.sha256(out.read_bytes()).hexdigest())


if __name__=='__main__':
    if len(sys.argv)==2:
        prepare(Path(sys.argv[1]).resolve())
    else:
        package(Path(sys.argv[1]),Path(sys.argv[2]))
