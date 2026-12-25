"""Guard cost and upload boundaries without using a GitHub token or running a simulator."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
flow = (root/'.github/workflows/ios-check.yml').read_text('utf8')
mac = (root/'Tools/check-mac.sh').read_text('utf8')
assert '  workflow_dispatch:' in flow and 'default: quick' in flow
assert 'queue: max' in flow and 'cancel-in-progress: false' in flow
assert flow.count("github.event.repository.visibility == 'public'") == 2
assert flow.count('actions/upload-artifact@') == 1 and 'retention-days: 1\n' in flow
assert flow.index('20971520') < flow.index('actions/upload-artifact@') < flow.index('upgrade" upgrade') < flow.index('ui" ui')
assert flow.count("if: ${{ inputs.mode == 'package' || inputs.mode == 'full' }}") == 2
assert flow.count("if: ${{ inputs.mode == 'regression' || inputs.mode == 'full' }}") == 3
assert "CHAOXI_SKIP_PACKAGE: ${{ (inputs.mode == 'regression' || inputs.mode == 'targeted')" in flow
assert 'if [[ "${CHAOXI_SKIP_PACKAGE:-false}" != true ]]; then build_device || exit 1; fi' in mac
assert mac.index('CHAOXI_DEVICE_ONLY') < mac.index('swiftc -parse-as-library') < mac.index('CHAOXI_SKIP_PACKAGE')
assert 'runs-on: ${{ inputs.intel && \'macos-26-intel\' || \'macos-26\' }}' in flow
print('PASS   Manual public standard runners, no IPA in regression mode, one short-lived upload before simulator stages')
