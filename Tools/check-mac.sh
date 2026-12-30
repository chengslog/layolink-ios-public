#!/bin/bash
# This script never uploads source code, changes a signing team or touches an existing simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]] || ! command -v xcodebuild >/dev/null; then
  echo "Full iOS verification requires a Mac with Xcode and an installed iOS simulator." >&2
  exit 2
fi
if [[ $# -gt 0 ]]; then
  out="$1"
  mkdir -p "$out"
  out="$(cd "$out" && pwd -P)"
else
  mkdir -p "$PWD/Build"
  out="$(mktemp -d "$PWD/Build/check.XXXXXXXX")"
fi
if [[ -e "$out/result.xcresult" || -e "$out/evidence" ]]; then
  echo "Use an empty output directory to keep previous results intact." >&2
  exit 2
fi
mkdir -p "$out/evidence"
echo "Saving evidence in $out/evidence"
xcodebuild -version | tee "$out/evidence/xcode.txt"
xcrun --sdk iphoneos --show-sdk-version | tee "$out/evidence/ios-sdk.txt"
status=0
check_project() (
  set -e
  node Tools/icon.cjs --check || exit 1
  plutil -lint ChaoXi.xcodeproj/project.pbxproj || exit 1
  plutil -convert json -o "$out/project.json" ChaoXi.xcodeproj/project.pbxproj || exit 1
  python3 -B Tools/verify-project.py "$out/project.json" | tee "$out/evidence/project.txt"
)
phase="${2:-all}"
common=(-project ChaoXi.xcodeproj -scheme ChaoXi -configuration Debug)
if [[ "$phase" == all || "$phase" == core ]]; then
check_project || exit 1
for target in ChaoXi StudioShare; do
  expected=Share/Inbox.entitlements
  if [[ "$target" == ChaoXi && -f Build/SIWC/Native.xcconfig ]]; then expected=SIWC.entitlements; fi
  for config in Debug Release; do
    xcodebuild -project ChaoXi.xcodeproj -target "$target" -configuration "$config" -sdk iphoneos -showBuildSettings |
      awk -v path="$expected" '$1 == "CODE_SIGN_ENTITLEMENTS" { found=1; if ($3 != path) exit 1 } END { if (!found) exit 1 }'
  done
done
python3 -B Tools/check-public.py
python3 -B Tools/check-appearance.py
python3 -B Tools/test-helpers.py
build_device() {
  local app="$out/device/Build/Products/Debug-iphoneos/ChaoXi.app"
  xcodebuild "${common[@]}" -destination 'generic/platform=iOS' \
    -derivedDataPath "$out/device" ONLY_ACTIVE_ARCH=NO CODE_SIGN_ENTITLEMENTS= CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build \
    2>&1 | tee "$out/evidence/device-build.log" || return 1
  [[ -d "$app" ]] || return 1
  if ! python3 -B Tools/package-device.py "$app" "$out/evidence/LayoLink-unsigned.ipa" \
       2>&1 | tee "$out/evidence/device-package.txt"; then
    # Keep a failed archive out of the delivery folder. Preserve the unsigned
    # device build for offline diagnostics without requesting another Mac run.
    if [[ -f "$out/evidence/LayoLink-unsigned.ipa" ]]; then
      mv "$out/evidence/LayoLink-unsigned.ipa" "$out/rejected.ipa" || return 1
    fi
    if [[ ! -e "$app/embedded.mobileprovision" && ! -e "$app/_CodeSignature" ]]; then
      ditto -c -k --norsrc --keepParent "$app" "$out/evidence/unsigned-app-diagnostic.zip"
    fi
    return 1
  fi
}
if [[ "${CHAOXI_DEVICE_ONLY:-false}" == true ]]; then
  build_device || exit 1
  echo "PASS   Unsigned iPhone package only. Simulator tests were not requested."
  exit 0
fi
# Check the complete app against the actual Apple SDK before booting a simulator.
xcrun --sdk iphoneos swiftc -parse-as-library -typecheck -target arm64-apple-ios17.0 \
  -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -swift-version 5 -DDEBUG -module-name ChaoXi \
  Core/*.swift App/*.swift 2>&1 | tee "$out/evidence/ios-types.log"
xcrun --sdk iphoneos swiftc -parse-as-library -typecheck -application-extension -target arm64-apple-ios17.0 \
  -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -swift-version 5 -DDEBUG -module-name StudioShare \
  Core/ShareInbox.swift Share/ShareController.swift 2>&1 | tee "$out/evidence/share-types.log"
xcodebuild -project ChaoXi.xcodeproj -list -json > "$out/evidence/targets.json"
xcrun --sdk macosx swiftc -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
  -target "$(uname -m)-apple-macosx14.0" -swift-version 5 -whole-module-optimization -num-threads 3 Core/*.swift Validation/main.swift \
  -o "$out/validate" 2>&1 | tee "$out/evidence/domain-build.log"
xcrun --sdk macosx swiftc -swift-version 5 -whole-module-optimization -parse-as-library \
  -D STUDIO_SIMULATION -num-threads 3 Core/*.swift App/AssistantService.swift Validation/StudioFlow.swift -o "$out/StudioFlow"
"$out/StudioFlow"
xcrun --sdk macosx swiftc -swift-version 5 -whole-module-optimization -parse-as-library \
  -num-threads 3 Core/*.swift Validation/LocalAuthFlow.swift -o "$out/LocalAuthFlow"
"$out/LocalAuthFlow"
mkdir -m 700 "$out/interop"
node Tools/interop.cjs send "$out/interop"
CHAOXI_INTEROP="$out/interop" "$out/validate" "$PWD" | tee "$out/evidence/domain.txt"
node Tools/interop.cjs receive "$out/interop" | tee "$out/evidence/interop.txt"

if [[ "${CHAOXI_SKIP_PACKAGE:-false}" != true ]]; then build_device || exit 1; fi
if [[ "$phase" == core ]]; then exit 0; fi
fi
# Use a distinct disposable device for each simulator pass.
pair="$(xcrun simctl list -j | python3 -B Tools/simulator.py)"
read -r kind runtime <<< "$pair"
echo "$kind $runtime" | tee "$out/evidence/runtime.txt"
device="$(xcrun simctl create "ChaoXi-Test-$$" "$kind" "$runtime")"
if ! [[ "$device" =~ ^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ ]]; then
  echo "Unexpected simulator identifier." >&2
  exit 1
fi
cleanup() {
  xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
  xcrun simctl delete "$device" >/dev/null 2>&1 || true
}
trap cleanup EXIT
xcrun simctl boot "$device"
xcrun simctl status_bar "$device" override --time "9:41" --batteryLevel 100 --batteryState charged --wifiBars 3 --cellularBars 4 || true
xcrun simctl bootstatus "$device" -b
if [[ "$phase" == upgrade ]]; then
  python3 -B Tools/upgrade-simulator.py "$device" "$out"
  exit 0
fi
# Seed only this temporary simulator, using artificial text and a generated image.
cat > "$out/sample.swift" <<'SWIFT'
import AppKit
let image = NSImage(size:NSSize(width:1000,height:500))
image.lockFocus()
NSColor.white.setFill()
NSBezierPath(rect:NSRect(x:0,y:0,width:1000,height:500)).fill()
("Library appointment" as NSString).draw(at:NSPoint(x:40,y:200),withAttributes:[.font:NSFont.systemFont(ofSize:82),.foregroundColor:NSColor.black])
image.unlockFocus()
try NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
SWIFT
swift "$out/sample.swift" "$out/Daily.png"
xcrun simctl addmedia "$device" "$out/Daily.png"
xcrun simctl launch "$device" com.apple.DocumentsApp || true
sleep 3
python3 - "$device" <<'PY'
import pathlib,sys,plistlib
base=pathlib.Path.home()/'Library/Developer/CoreSimulator/Devices'/sys.argv[1]/'data/Containers/Shared/AppGroup'
for p in base.glob('*/.com.apple.mobile_container_manager.metadata.plist'):
    if plistlib.loads(p.read_bytes()).get('MCMMetadataIdentifier')=='group.com.apple.FileProvider.LocalStorage':
        storage=p.parent/'File Provider Storage'
        storage.mkdir(exist_ok=True)
        (storage/'DailySample.txt').write_text('Daily sample')
        print('Seeded local document')
PY
xcrun simctl terminate "$device" com.apple.DocumentsApp || true
# Reuse only this run's test build, with the same scheme, SDK and destination.
simulator=("${common[@]}" -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$out/simulator")
xcodebuild "${simulator[@]}" build-for-testing 2>&1 | tee "$out/evidence/simulator-build.log"
# Keep a screenshot of the actual app even if the UI test runner cannot start.
app="$out/simulator/Build/Products/Debug-iphonesimulator/ChaoXi.app"
if [[ -d "$app" ]] && xcrun simctl install "$device" "$app" && \
   xcrun simctl launch "$device" com.chengslog.chaoxi -ChaoXiScreens -AppleLanguages "(zh-Hans)" -AppleLocale zh_CN; then
  sleep 2
  xcrun simctl io "$device" screenshot "$out/evidence/Launch.png" || true
  xcrun simctl terminate "$device" com.chengslog.chaoxi || true
  # Record the unmodified simulator Home Screen after installation for visual review.
  sleep 2
  xcrun simctl io "$device" screenshot "$out/evidence/HomeScreen.png" || true
fi
if [[ "${CHAOXI_UPDATE_REGRESSION:-false}" == true && "${CHAOXI_RECEIPT:-false}" != true ]]; then
  python3 - "$device" "$out/evidence/cards" <<'PY'
import json,subprocess,sys,uuid,time,pathlib
folder=pathlib.Path(sys.argv[2])
folder.mkdir()
def sim(*args): subprocess.run(["xcrun","simctl",*args],check=True)
import runpy
scene_ready = runpy.run_path("Tools/export-scenes.py")["scene_ready"]
def capture(path):
    for delay in (3.0, 1.25, 1.75, 2.5, 4.0):
        time.sleep(delay)
        sim("io",sys.argv[1],"screenshot",str(path))
        if scene_ready(path):
            return
        print("Waiting for content in", path.name, flush=True)
        path.unlink()
    raise SystemExit("No rendered content for " + path.name)
cases=["待办","项目","区域","公司","ETF","交易","复盘","想法","文章","账户","持仓","分红","转账","兑换","转入","利息","手记","跟踪","多项","批量","别名","常用指令"]
for i,name in enumerate(cases):
    row={"类型":name,"标题":"核对资料","正文":"记录本周进展与下一步安排。","日期":"2026-01-12","周期":"周复盘","方向":"买入","数量":"12","账户":"测试账户","币种":"CNY","成交状态":"已成交","图标":"星星","颜色":"薄荷绿","账户类型":"现金","关联待办":"仅跟踪"}
    if i==0: row["标题"]="整理本月项目材料并检查每一项任务的截止日期"
    if 11<=i<=15: row.update(类型="资金",类别=name,金额="30")
    rows=[row]
    if i in [18,19]: rows=[{"类型":kind,"标题":"工作安排 "+str(j)} for j,kind in enumerate(["待办","项目","想法"] if i==18 else ["待办"]*3)]
    store=str(uuid.uuid4()).upper()
    args=["-ChaoXiScreens","-TestStorage",store,"-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-CardLayoutTest",json.dumps({"reply":"核对","cards":rows},ensure_ascii=False)]
    if i%2: args+=["-test.assistant."+store,"深色"]
    if i%4==0: args+=["-CompactFixture","-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityM"]
    sim("launch",sys.argv[1],"com.chengslog.chaoxi",*args)
    capture(folder/("%02d.png"%i))
    sim("terminate",sys.argv[1],"com.chengslog.chaoxi")
for i,state in enumerate(["-SignedOutPlan","-ExpiredPlan","-ConsentPlan","-AuthorizedPlan"]):
    args=["-ChaoXiScreens","-TestStorage",str(uuid.uuid4()),"-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-ServiceFixture","-ShowServiceTest",state]
    if i==3: args+=["-CompactFixture","-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityM"]
    sim("launch",sys.argv[1],"com.chengslog.chaoxi",*args)
    capture(folder/("service%d.png"%i))
    sim("terminate",sys.argv[1],"com.chengslog.chaoxi")
# Only simulator-only fixture routes, each with an isolated UUID archive.
screens=("today","tasks","journal","settings","appearance","assistant","assistant-mixed")
cases=[(page,preset,style,[]) for preset in ("air_glass","soft_monolith") for style in ("light","dark") for page in screens]
cases.extend((page,"air_glass","light",["-CompactFixture"]) for page in screens)
cases.extend((page,preset,style,["-OpaqueFixture","-LeftFixture"])
             for preset in ("air_glass","soft_monolith") for style in ("light","dark")
             for page in ("today","tasks","journal","settings","appearance","assistant"))
cases.extend((page,"air_glass","light",[]) for page in ("funds","company","trade-detail","new-entry","selection"))
large=["-CompactFixture","-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityM"]
cases.extend((page,"air_glass","light",large) for page in ("today","tasks","journal","settings","appearance","funds","company","trade-detail"))
for page,preset,style,options in cases:
    store=str(uuid.uuid4()).upper()
    label="-".join([page,preset,style])+("-320-large" if options==large else "-320" if "-CompactFixture" in options else "-opaque-left" if options else "")
    args=["-ChaoXiScreens","-TestStorage",store,"-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN",
          "-test.assistant."+store,"浅色" if style=="light" else "深色","-test.theme."+store,preset,"-Scene49",page]+options
    sim("launch",sys.argv[1],"com.chengslog.chaoxi",*args)
    capture(folder/(label+".png"))
    sim("terminate",sys.argv[1],"com.chengslog.chaoxi")
print("PASS   Captured",len(cases),"synthetic landing page layouts")
PY
fi
selection=(-parallel-testing-enabled NO)
if [[ "${CHAOXI_RECEIPT:-false}" == true ]]; then
  for test in testConversation47 testDuplicate47 testDailyRepeat; do
    selection+=("-only-testing:ChaoXiUITests/ChaoXiUITests/$test")
  done
elif [[ "${CHAOXI_ENTRY_CONTROLS:-false}" == true ]]; then
  selection+=("-only-testing:ChaoXiUITests/ChaoXiUITests/testEntryInteractions")
elif [[ "${CHAOXI_UPDATE_REGRESSION:-false}" == true ]]; then
  for test in testStableNavigation49 testCompactColumns49 testPrivateFigures49 testBuild50VisualAndNavFixes testEveningAndLogbook testHomeShortcutsClearFixedDock testFloatingNavigationAndDetailAdd testAppearanceSelectionAndRelaunch testSPrivateTradeAndFundsAreSeparate testDProjectCardPreservesHeaderAndNote testLedgerTail49 testMixedLedgerJump49 testHomeSyncStatusAndReturnToEachTab testTaskPageRoundTrips testArchiveNavigation49 testConversation47 testDuplicate47 testDailyLayout testDailyServices testDailyDocument testDailyPhoto testDailyRepeat testDailyAudio testDailyLink; do
    selection+=("-only-testing:ChaoXiUITests/ChaoXiUITests/$test")
  done
fi
xcodebuild "${simulator[@]}" "${selection[@]}" \
  -resultBundlePath "$out/result.xcresult" test-without-building \
  2>&1 | tee "$out/evidence/simulator.log" || status=$?
container="$(xcrun simctl get_app_container "$device" com.chengslog.chaoxi data 2>/dev/null || true)"
if [[ -n "$container" && -f "$container/tmp/cx-lift-test.log" ]]; then
  cp "$container/tmp/cx-lift-test.log" "$out/evidence/lift.log"
fi
if [[ -d "$out/result.xcresult" ]]; then
  xcrun xcresulttool get test-results summary --path "$out/result.xcresult" \
      > "$out/evidence/tests.json" || echo "Read the test summary in result.xcresult." >&2
  xcrun xcresulttool export attachments --path "$out/result.xcresult" \
      --output-path "$out/evidence/screens" || echo "Open the result bundle in Xcode for attachments." >&2
fi
if [[ "${CHAOXI_UPDATE_REGRESSION:-false}" == true && "${CHAOXI_RECEIPT:-false}" != true && "${CHAOXI_ENTRY_CONTROLS:-false}" != true ]]; then
  python3 -B Tools/export-scenes.py "$out/evidence" || status=1
fi
if [[ $status -ne 0 ]]; then exit "$status"; fi
if [[ "${CHAOXI_UPDATE_REGRESSION:-false}" == true ]]; then
  python3 -B Tools/check-results.py "$out/evidence" "${selection[@]:2}"
  echo "PASS   Unsigned iOS build and targeted update regression"
  exit 0
fi
python3 -B Tools/check-results.py "$out/evidence"
echo "PASS   Unsigned iOS build and simulator checks"
