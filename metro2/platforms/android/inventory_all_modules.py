"""Static Android readiness inventory for every registered Metro2 module.

This command never starts Godot, runs a scene, or builds an APK.
It deliberately does not claim that a module is Android-compatible merely
because its scene exists: that requires the authored Android integration.
"""
from pathlib import Path
import json
import re
import sys

ROOT = Path(__file__).resolve().parents[2]
CATALOG = ROOT / "modules/core/module_catalog.gd"
CONFIG = ROOT / "platforms/android/source-lock.json"
BASELINE = ROOT / "platforms/android/published-module-baseline.json"
OUT = ROOT.parent / "build/android/logs/all-modules-readiness.json"


def main() -> int:
    text = CATALOG.read_text(encoding="utf-8")
    match = re.search(r"const SCENES\s*:=\s*\{(.*?)\n\}", text, re.S)
    if not match:
        raise SystemExit("Cannot read module catalog SCENES")
    modules = dict(re.findall(r'"([^"]+)"\s*:\s*"res://([^"]+)"', match.group(1)))
    if not modules:
        raise SystemExit("Empty module catalog")
    baseline = json.loads(BASELINE.read_text(encoding="utf-8"))["modules"]
    rows = []
    for module, scene in sorted(modules.items()):
        present = (ROOT / scene).is_file()
        published = baseline.get(module)
        rows.append({"module": module, "scene": "res://" + scene,
                     "scene_present": present,
                     "published_source_commit": published["source_commit"] if published else None,
                     "source_status": "PUBLISHED_BASELINE_KNOWN" if published else "NO_PUBLISHED_BASELINE",
                     "android_compatibility": "NOT_VERIFIED",
                     "reason": "Published commit is a baseline, not proof the integration branch contains its files or Android compatibility"})
    issues = [r["module"] + ": missing scene" for r in rows if not r["scene_present"]]
    issues.extend(r["module"] + ": no published source baseline" for r in rows if r["source_status"] == "NO_PUBLISHED_BASELINE")
    if not CONFIG.is_file():
        issues.append("Android source-lock.json is missing: do not bypass the source gate")
    else:
        try:
            cfg = json.loads(CONFIG.read_text(encoding="utf-8"))
            if not isinstance(cfg.get("source_locks"), list):
                issues.append("Android source-lock.json lacks source_locks")
            if not isinstance(cfg.get("available_places"), dict):
                issues.append("Android source-lock.json lacks available_places")
        except (ValueError, OSError) as exc:
            issues.append("Android source-lock.json invalid: " + str(exc))
    report = {"scope": "all registered modules", "module_count": len(rows),
              "modules": rows, "published_baseline_count": len(baseline), "blocking_issues": issues,
              "status": "BLOCKED" if issues else "SOURCE_INVENTORY_ONLY",
              "note": "No Android compatibility, APK, or publication is asserted."}
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
    print(json.dumps({"module_count": len(rows), "blocking_issues": issues,
                      "report": str(OUT)}, ensure_ascii=False))
    return 1 if issues else 0


if __name__ == "__main__":
    sys.exit(main())
