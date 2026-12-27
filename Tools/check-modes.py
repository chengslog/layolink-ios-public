"""Guard cost and upload boundaries without using a GitHub token or running a simulator."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
flow = (root/'.github/workflows/ios-check.yml').read_text('utf8')
mac = (root/'Tools/check-mac.sh').read_text('utf8')
assert '  workflow_dispatch:' in flow and 'default: quick' in flow
assert 'queue: max' in flow and 'cancel-in-progress: false' in flow
jobs = re.split(r"^  \w+:\n", flow.split("\njobs:\n",1)[1],flags=re.M)[1:]
assert len(jobs) == 5
for job in jobs:
    assert "github.event.repository.visibility == 'public'" in job.split('steps:',1)[0]
    assert re.search(r"^    runs-on: (ubuntu-24\.04|macos-26|\$\{\{ inputs\.intel && 'macos-26-intel' \|\| 'macos-26' \}\})$",job,re.M)
uploads = flow.split('actions/upload-artifact@')[1:]
assert len(uploads) == 3
paths = []
for upload in uploads:
    block = upload.split('retention-days:',1)
    assert block[1].splitlines()[0].strip() == "1"
    assert re.fullmatch(r"[a-f0-9]{40}", block[0].split()[0])
    paths.append(block[0].split("path: ",1)[1].split('\n          if-no-files-found:',1)[0].strip())
folder = "$" + "{{ runner.temp }}/check/evidence/"
assert sorted(paths) == [folder + "LayoLink-unsigned.ipa"] + [folder + "cards/*.png"] * 2
verify = flow.split("\n  verify:\n",1)[1]
assert verify.index('20971520') < verify.index('actions/upload-artifact@') < verify.index('upgrade" upgrade') < verify.index('ui" ui')
assert flow.count("if: ${{ inputs.mode == 'package' || inputs.mode == 'full' }}") == 2
assert flow.count("if: ${{ inputs.mode == 'regression' || inputs.mode == 'full' }}") == 3
assert "CHAOXI_SKIP_PACKAGE: ${{ (inputs.mode == 'regression' || inputs.mode == 'targeted' || inputs.mode == 'core')" in flow
assert 'if [[ "${CHAOXI_SKIP_PACKAGE:-false}" != true ]]; then build_device || exit 1; fi' in mac
assert mac.index('CHAOXI_DEVICE_ONLY') < mac.index('swiftc -parse-as-library') < mac.index('CHAOXI_SKIP_PACKAGE')
assert 'runs-on: ${{ inputs.intel && \'macos-26-intel\' || \'macos-26\' }}' in flow
print('PASS   Manual public standard runners, no IPA in regression mode, one IPA path and two synthetic PNG paths, one-day retention')
