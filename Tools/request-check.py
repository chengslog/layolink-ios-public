"""Manual dispatch with a same-revision check. Never cancel an active run."""
import argparse
import json
import subprocess

parser = argparse.ArgumentParser()
parser.add_argument('mode', choices=['quick','package','regression','full','targeted'])
parser.add_argument('--intel', action='store_true')
args = parser.parse_args()
repo = 'chengslog/layolink-ios-public'
workflow = 'ios-check.yml'
def command(*cmd):
    return subprocess.check_output(cmd,text=True,encoding='utf8').strip()
branch = command('git','branch','--show-current')
revision = command('git','rev-parse','HEAD')
if not branch or command('git','status','--porcelain'):
    raise SystemExit('Use a clean checkout of the public branch')
def api(path):
    return json.loads(command('gh','api','repos/'+repo+('/'+path if path else '')))
if api('')['private'] or api('commits/'+branch)['sha'] != revision:
    raise SystemExit('The public branch and local commit must match')
runs = api('actions/workflows/'+workflow+'/runs?head_sha='+revision+'&per_page=100')['workflow_runs']
if any(r['status'] != 'completed' for r in runs):
    raise SystemExit('This revision already has a pending or active check')
if args.mode in ('package','full'):
    for run in runs:
        artifacts = api('actions/runs/'+str(run['id'])+'/artifacts')['artifacts']
        if any(not a['expired'] and a['name']=='LayoLink-unsigned' for a in artifacts):
            raise SystemExit('Reuse the existing IPA and choose regression for tests: '+run['html_url'])
subprocess.run(['gh','workflow','run',workflow,'--repo',repo,'--ref',branch,'-f','mode='+args.mode,
                '-f','intel='+str(args.intel).lower()],check=True)
