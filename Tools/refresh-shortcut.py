"""Generate a local Shortcuts template without account, VPN profile or signing identifiers."""
from pathlib import Path
import plistlib
import sys
from uuid import uuid4


def action(kind, **parameters):
    return dict(WFWorkflowActionIdentifier="is.workflow.actions." + kind,
                WFWorkflowActionParameters=dict(UUID=str(uuid4()).upper(), **parameters))


# The VPN profile and SideStore App Intent are device-specific. Rebind in Shortcuts.
actions = [
    action("comment", WFCommentActionText="先新建「SideStore 刷新全部」并放入 SideStore 的 Refresh All Apps。为下面两处 VPN 选择本机 LocalDevVPN。"),
    action("vpn.set", WFVPNOperation="Connect"),
    action("delay", WFDelayTime=5.0),
    action("runworkflow", WFWorkflowName="SideStore 刷新全部"),
    action("delay", WFDelayTime=10.0),
    action("vpn.set", WFVPNOperation="Disconnect"),
    action("notification", WFNotificationActionTitle="叠应续签",
           WFNotificationActionBody="刷新动作已返回，请核对 My Apps 中两个到期日。"),
]
workflow = dict(WFWorkflowActions=actions, WFWorkflowMinimumClientVersion=900,
                WFWorkflowMinimumClientVersionString="900",
                WFWorkflowIcon=dict(WFWorkflowIconStartColor=463140863, WFWorkflowIconGlyphNumber=59846),
                WFWorkflowInputContentItemClasses=[], WFWorkflowTypes=[], WFWorkflowImportQuestions=[])
with Path(sys.argv[1]).open("xb") as out:
    plistlib.dump(workflow, out, fmt=plistlib.FMT_BINARY)
