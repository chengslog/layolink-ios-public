"""Run with uv run --with tree-sitter --with tree-sitter-swift python Tools/check-assistant.py."""
from pathlib import Path
import tree_sitter_swift
from tree_sitter import Language, Parser

root = Path(__file__).resolve().parents[1]
parser = Parser(Language(tree_sitter_swift.language()))
def inspect(path):
    data = (root / path).read_bytes()
    tree = parser.parse(data)
    stack = [tree.root_node]
    errors = []
    while stack:
        node = stack.pop()
        if node.is_error or node.is_missing:
            errors.append((node.start_point, data[node.start_byte:node.end_byte][:80]))
        else:
            stack.extend(node.children)
    if errors:
        print(path, errors[:12])
    return len(errors)

paths = ['Core/StudioActions.swift','Core/StudioAttachments.swift','App/AssistantAttachments.swift','App/AssistantDeck.swift','App/AssistantService.swift','App/PlanSession.swift',
         'App/StudioSettings.swift','Core/AssistantCards.swift','Core/AssistantReports.swift','Core/PlanProtocol.swift']
assert not sum(map(inspect, paths))
print("PASS   Assistant source parsing (tree-sitter, not an SDK typecheck)")


# Keep generated outputs and test data outside the worktree. The simulator defines a
# test-only plan transport and an access trap instead of a credential store.
import subprocess
import sys
import tempfile

if "--flow" in sys.argv:
    with tempfile.TemporaryDirectory(prefix="studio-flow-") as folder:
        binary = Path(folder) / ("StudioFlow.exe" if sys.platform == "win32" else "StudioFlow")
        flags = sys.argv[sys.argv.index("--flow")+1:]
        subprocess.run(["swiftc","-swift-version","5","-whole-module-optimization","-warnings-as-errors",
                        "-parse-as-library","-D","STUDIO_SIMULATION",*flags,
                        *sorted((root/"Core").glob("*.swift")),root/"App/AssistantService.swift",
                        root/"Validation/StudioFlow.swift","-o",binary],cwd=root,check=True)
        subprocess.run([binary],cwd=root,check=True)
