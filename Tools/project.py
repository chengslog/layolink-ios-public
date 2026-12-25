"""Rebuild the three-target Xcode project without a package manager or Apple credentials."""
from pathlib import Path
import hashlib, json, re
import xml.etree.ElementTree as xml
from release_versions import VERSION, BUILD
base = Path(__file__).resolve().parents[1]
project = base/'ChaoXi.xcodeproj'
schemes = project/'xcshareddata'/'xcschemes'
schemes.mkdir(exist_ok=True, parents=True)
objects = {}
def ref(key):
    return hashlib.sha256(('ChaoXi:' + key).encode('utf8')).hexdigest().upper()[:24]
def obj(identifier,isa,**values):
    uid=ref(identifier)
    assert uid not in objects
    objects[uid]=dict(isa=isa,**values)
    return uid
def block(value,level=0):
    pad='\t'*level
    if isinstance(value,dict):
        return '{\n'+''.join(pad+'\t'+block(k)+' = '+block(v,level+1)+';\n' for k,v in value.items())+pad+'}'
    if isinstance(value,list):
        return '(\n'+''.join(pad+'\t'+block(i,level+1)+',\n' for i in value)+pad+')'
    if re.fullmatch(r'[A-Za-z0-9_./]+',str(value)):return str(value)
    return json.dumps(str(value),ensure_ascii=False)

targets=['ChaoXi','ChaoXiUITests','StudioShare']
groups,products=[],[]
sources={k:[] for k in targets}
resources=[]
for directory in ['Core','App','Resources','UITests','Share']:
    children=[]
    target=targets[2 if directory=='Share' else int(directory=='UITests')]
    for path in sorted((base/directory).iterdir()):
        if path.suffix not in ['.swift','.json','.xcassets','.txt']:continue
        name=directory+'/'+path.name
        kind={'.swift':'sourcecode.swift','.json':'text.json','.txt':'text','.xcassets':'folder.assetcatalog'}[path.suffix]
        child=obj(name,'PBXFileReference',lastKnownFileType=kind,path=path.name,sourceTree='<group>')
        children.append(child)
        build=obj(name+'-build','PBXBuildFile',fileRef=child)
        (sources[target] if kind=='sourcecode.swift' else resources).append(build)
    groups.append(obj(directory,'PBXGroup',children=children,path=directory,sourceTree='<group>'))
for i,t in enumerate(targets):
    ext=['app','xctest','appex'][i]
    products.append(obj(t+'-product','PBXFileReference',explicitFileType=['wrapper.application','wrapper.cfbundle','wrapper.app-extension'][i],
                        includeInIndex=0,path=t+'.'+ext,sourceTree='BUILT_PRODUCTS_DIR'))
groups.append(obj('products','PBXGroup',children=products,name='Products',sourceTree='<group>'))
app_config = obj('Main.xcconfig','PBXFileReference',lastKnownFileType='text.xcconfig',path='Main.xcconfig',sourceTree='<group>')
groups.append(app_config)
obj('main','PBXGroup',children=groups,sourceTree='<group>')
def config_list(target):
    settings=[]
    for name in ['Debug','Release']:
        debug=name=='Debug'
        if target=='project':
            conf=dict(CLANG_ENABLE_MODULES='YES',CLANG_ENABLE_OBJC_ARC='YES',
                      CLANG_CXX_LANGUAGE_STANDARD='gnu++20',GCC_C_LANGUAGE_STANDARD='gnu17',
                      ENABLE_USER_SCRIPT_SANDBOXING='YES',IPHONEOS_DEPLOYMENT_TARGET='17.0',
                      SDKROOT='iphoneos',SWIFT_VERSION='5.0',SWIFT_OPTIMIZATION_LEVEL='-Onone' if debug else '-O',
                      DEBUG_INFORMATION_FORMAT='dwarf' if debug else 'dwarf-with-dsym',
                      SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG $(inherited)' if debug else '$(inherited)',
                      ONLY_ACTIVE_ARCH='YES' if debug else 'NO',ENABLE_TESTABILITY='YES' if debug else 'NO')
        else:
            conf=dict(PRODUCT_NAME='$(TARGET_NAME)',GENERATE_INFOPLIST_FILE='YES',CURRENT_PROJECT_VERSION=BUILD,
                      MARKETING_VERSION=VERSION,CODE_SIGN_STYLE='Automatic',TARGETED_DEVICE_FAMILY='1',
                      SUPPORTED_PLATFORMS='iphoneos iphonesimulator',SUPPORTS_MACCATALYST='NO',SWIFT_VERSION='5.0')
            if target==targets[0]:
                conf.update(PRODUCT_BUNDLE_IDENTIFIER='com.chengslog.chaoxi',
                            INFOPLIST_KEY_CFBundleDisplayName='叠应',INFOPLIST_FILE='Info.plist',
                            ENABLE_DEBUG_DYLIB='NO',SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD='NO',
                            INFOPLIST_KEY_UIApplicationSceneManifest_Generation='YES',
                            INFOPLIST_KEY_UILaunchScreen_Generation='YES',
                            INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents='YES',
                            INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone='UIInterfaceOrientationPortrait',
                            ASSETCATALOG_COMPILER_APPICON_NAME='AppIcon',
                            LD_RUNPATH_SEARCH_PATHS=['$(inherited)','@executable_path/Frameworks'])
            elif target==targets[2]:
                conf.update(PRODUCT_BUNDLE_IDENTIFIER='com.chengslog.chaoxi.studio-share',SKIP_INSTALL='YES',
                            INFOPLIST_FILE='Share/Info.plist',APPLICATION_EXTENSION_API_ONLY='YES',
                            CODE_SIGN_ENTITLEMENTS='Share/Inbox.entitlements',
                            LD_RUNPATH_SEARCH_PATHS=['$(inherited)','@executable_path/Frameworks','@executable_path/../../Frameworks'])
            else:
                conf.update(PRODUCT_BUNDLE_IDENTIFIER='com.chengslog.chaoxi.uitests',
                            TEST_TARGET_NAME=targets[0],SKIP_INSTALL='YES',
                            LD_RUNPATH_SEARCH_PATHS=['$(inherited)','@executable_path/Frameworks','@loader_path/Frameworks'])
        extra = dict(baseConfigurationReference=app_config) if target == targets[0] else {}
        settings.append(obj(target+name,'XCBuildConfiguration',buildSettings=conf,name=name,**extra))
    return obj(target+'-configs','XCConfigurationList',buildConfigurations=settings,defaultConfigurationIsVisible=0,
               defaultConfigurationName='Release')
proxy=obj('app-proxy','PBXContainerItemProxy',containerPortal=ref('project'),proxyType=1,
          remoteGlobalIDString=ref(targets[0]),remoteInfo=targets[0])
dep=obj('app-dependency','PBXTargetDependency',target=ref(targets[0]),targetProxy=proxy)
sources[targets[2]].append(obj('share-inbox-source','PBXBuildFile',fileRef=ref('Core/ShareInbox.swift')))
share_proxy=obj('share-proxy','PBXContainerItemProxy',containerPortal=ref('project'),proxyType=1,
                remoteGlobalIDString=ref(targets[2]),remoteInfo=targets[2])
share_dep=obj('share-dependency','PBXTargetDependency',target=ref(targets[2]),targetProxy=share_proxy)
embedded=obj('share-embedded','PBXBuildFile',fileRef=products[2],settings={'ATTRIBUTES':['RemoveHeadersOnCopy']})
embed=obj('share-copy','PBXCopyFilesBuildPhase',buildActionMask=2147483647,files=[embedded],
          name='Embed App Extensions',dstPath='',dstSubfolderSpec=13,runOnlyForDeploymentPostprocessing=0)
for i,target in enumerate(targets):
    phases=[obj(target+kind,'PBX'+kind+'BuildPhase',buildActionMask=2147483647,files=files,
                runOnlyForDeploymentPostprocessing=0)
            for kind,files in [('Sources',sources[target]),('Frameworks',[]),('Resources',resources if not i else [])]]
    if not i: phases.append(embed)
    obj(target,'PBXNativeTarget',buildConfigurationList=config_list(target),buildPhases=phases,
        buildRules=[],dependencies=[[share_dep],[dep],[]][i], name=target,productName=target,
        productReference=products[i],productType='com.apple.product-type.'+['application','bundle.ui-testing','app-extension'][i])
attributes={'BuildIndependentTargetsInParallel':'YES','LastUpgradeCheck':'2600',
            'TargetAttributes':{ref(targets[0]):{'CreatedOnToolsVersion':'26.0'},
                                ref(targets[1]):{'CreatedOnToolsVersion':'26.0','TestTargetID':ref(targets[0])}}}
obj('project','PBXProject',attributes=attributes,buildConfigurationList=config_list('project'),
    compatibilityVersion='Xcode 14.0',developmentRegion='zh-Hans',hasScannedForEncodings=0,
    knownRegions=['zh-Hans','en','Base'],mainGroup=ref('main'),productRefGroup=ref('products'),
    projectDirPath='',projectRoot='',targets=list(map(ref,targets)))
tree=dict(archiveVersion=1,classes={},objectVersion=56,objects=objects,rootObject=ref('project'))
(project/'project.pbxproj').write_text('// !$*UTF8*$!\n'+block(tree)+'\n',encoding='utf8',newline='\n')

def child(parent,tag,**attrs):
    return xml.SubElement(parent,tag,attrs)
def reference(parent,index):
    return child(parent,'BuildableReference',BuildableIdentifier='primary',BlueprintIdentifier=ref(targets[index]),
                 BuildableName=targets[index]+['.app','.xctest'][index],BlueprintName=targets[index],
                 ReferencedContainer='container:ChaoXi.xcodeproj')
scheme=xml.Element('Scheme',LastUpgradeVersion='2600',version='1.7')
build=child(scheme,'BuildAction',parallelizeBuildables='YES',buildImplicitDependencies='YES')
entries=child(build,'BuildActionEntries')
for i in range(2):
    flag='NO' if i else 'YES'
    reference(child(entries,'BuildActionEntry',buildForTesting='YES',buildForRunning=flag,buildForProfiling=flag,
                    buildForArchiving=flag,buildForAnalyzing=flag),i)
debug={'selectedDebuggerIdentifier':'Xcode.DebuggerFoundation.Debugger.LLDB','selectedLauncherIdentifier':'Xcode.DebuggerFoundation.Launcher.LLDB'}
test=child(scheme,'TestAction',buildConfiguration='Debug',shouldUseLaunchSchemeArgsEnv='YES',**debug)
reference(child(child(test,'Testables'),'TestableReference',skipped='NO',parallelizable='NO'),1)
launch=child(scheme,'LaunchAction',buildConfiguration='Debug',launchStyle='0',useCustomWorkingDirectory='NO',ignoresPersistentStateOnLaunch='NO',
             debugDocumentVersioning='YES',allowLocationSimulation='YES',**debug)
reference(child(launch,'BuildableProductRunnable',runnableDebuggingMode='0'),0)
profile=child(scheme,'ProfileAction',buildConfiguration='Release',shouldUseLaunchSchemeArgsEnv='YES',
              savedToolIdentifier='',useCustomWorkingDirectory='NO',debugDocumentVersioning='YES')
reference(child(profile,'BuildableProductRunnable',runnableDebuggingMode='0'),0)
child(scheme,'AnalyzeAction',buildConfiguration='Debug')
child(scheme,'ArchiveAction',buildConfiguration='Release',revealArchiveInOrganizer='YES')
xml.indent(scheme,space='   ')
xml.ElementTree(scheme).write(schemes/'ChaoXi.xcscheme',encoding='UTF-8',xml_declaration=True)
print('ChaoXi.xcodeproj',len(objects),'objects, app',len(sources[targets[0]]),'Swift files, UI tests',len(sources[targets[1]]),'resources',len(resources))
