"""Create a disposable simulator-only project. No production app, services, credentials or assets."""
from pathlib import Path
import subprocess as sp
import shutil
import sys

src = Path(__file__).resolve().parents[1]
out = Path(sys.argv[1])
out.mkdir(exist_ok=False)
for folder in ['Core','App','Tools','UITests','Resources']:
    (out/folder).mkdir()
shutil.copy(src/'Probe/Loopback.swift',out/'App/Loopback.swift')
shutil.copy(src/'Probe/LoopbackTests.swift',out/'UITests/LoopbackTests.swift')
shutil.copy(src/'Tools/release_versions.py',out/'Tools/release_versions.py')
# Keep exactly the shipping state and query validator. No network transport or provider.
protocol=(src/'Core/PlanProtocol.swift').read_text(encoding='utf8')
callback=protocol[protocol.index('    static func code('):protocol.index('    static func allowsInference(')]
(out/'Core/Return.swift').write_text('''import Foundation
enum ChaoXiError:Error { case invalid(String) }
extension String {
    var nonempty:String? {
        let s = trimmingCharacters(in:.whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}
enum PlanProtocol {
'''+callback+'}\n',encoding='utf8')
source=(src/'Tools/project.py').read_text(encoding='utf8')
def replace(old,new):
    global source
    if source.count(old)!=1:
        raise SystemExit("Review project generator changes")
    source=source.replace(old,new)

replace("targets=['ChaoXi','ChaoXiUITests','StudioShare']","targets=['ChaoXi','ChaoXiUITests']")
replace("'Resources','UITests','Share'","'Resources','UITests'")
replace("elif target==targets[2]:","elif False:")
replace("INFOPLIST_KEY_CFBundleDisplayName='叠应',INFOPLIST_FILE='Info.plist',","INFOPLIST_KEY_CFBundleDisplayName='LoopbackLab',")
replace("ASSETCATALOG_COMPILER_APPICON_NAME='AppIcon',","")
replace("SUPPORTED_PLATFORMS='iphoneos iphonesimulator'","SUPPORTED_PLATFORMS='iphonesimulator'")
replace("    if not i: phases.append(embed)","")
replace("dependencies=[[share_dep],[dep],[]][i]","dependencies=[[],[dep]][i]")
source=source[:source.index("sources[targets[2]].append")] + source[source.index("for i,target in enumerate(targets):"):]
source=source.replace("com.chengslog.chaoxi","org.example.loopbacklab").replace("ChaoXi","LoopbackLab")
(out/'Main.xcconfig').write_text('// No entitlements or credentials.\n')
(out/'Tools/project.py').write_text(source,encoding='utf8')
sp.run([sys.executable,'-B',str(out/'Tools/project.py')],check=True)
