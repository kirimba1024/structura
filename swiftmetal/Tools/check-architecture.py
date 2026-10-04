import re
import sys
from pathlib import Path


SOURCE = Path(__file__).resolve().parents[1] / "Sources"
HEADLESS = {"Document", "Geometry", "Tools", "Streaming", "Cache", "WorldIO", "Resources", "Execution", "Diagnostics"}
PURE = {"Document", "Geometry", "Cache", "WorldIO", "Resources"}
UI_MODULES = {"AppKit", "SwiftUI", "UIKit", "Metal", "MetalKit"}
DECLARATION = re.compile(r"^(?:@\w+(?:\([^\n]*\))?\s+)*(?:(?:final|private|public|internal|nonisolated)\s+)*(?:struct|class|enum|actor|protocol)\s+(\w+)", re.MULTILINE)
IMPORT = re.compile(r"^\s*(?:@\w+\s+)*import(?:\s+(?:class|enum|func|let|protocol|struct|typealias|var))?\s+(\w+)", re.MULTILINE)


def violations(sources):
    owners = {}
    for path, text in sources.items():
        layer = path.relative_to(SOURCE).parts[0]
        owners.setdefault(layer, set()).update(DECLARATION.findall(text))
    problems = []
    for path, text in sources.items():
        layer = path.relative_to(SOURCE).parts[0]
        if layer not in HEADLESS | {"App", "Rendering"}:
            problems.append(f"{path.relative_to(SOURCE)} has no declared owner")
            continue
        if layer not in HEADLESS:
            continue
        imports = UI_MODULES.intersection(IMPORT.findall(text))
        if imports:
            problems.append(f"{path.relative_to(SOURCE)} imports UI/GPU modules: {', '.join(sorted(imports))}")
        forbidden = {"App", "Rendering"}
        if layer in PURE:
            forbidden.add("Streaming")
        if layer == "Execution":
            forbidden = set(owners) - {"Execution"}
        tokens = set(re.findall(r"\b\w+\b", text))
        for owner in sorted(forbidden):
            references = owners.get(owner, set()).intersection(tokens)
            if references:
                problems.append(f"{path.relative_to(SOURCE)} depends on {owner} types: {', '.join(sorted(references))}")
    return problems


def main():
    sources = {path: path.read_text() for path in SOURCE.rglob("*.swift")}
    problems = violations(sources)
    if problems:
        print("\n".join(problems), file=sys.stderr)
        return 1
    print(f"Architecture boundaries passed for {len(sources)} Swift files")
    return 0


if __name__ == "__main__":
    sys.exit(main())
