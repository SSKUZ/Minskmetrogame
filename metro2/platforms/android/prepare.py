"""TZ89 CI preparation only. Never imports Godot or executes game scenes."""
from pathlib import Path
import hashlib
import json
import shutil
import subprocess
import sys

REPO = Path(__file__).resolve().parents[3]
ROOT = REPO / "metro2"
CONFIG = json.loads((Path(__file__).parent / "source-lock.json").read_text())
LOGS = REPO / "build/android/logs"


def gate():
    LOGS.mkdir(parents=True, exist_ok=True)
    problems = []
    for item in CONFIG["source_locks"]:
        path = "metro2/" + item["path"]
        result = subprocess.run(["git", "rev-parse", "HEAD:" + path], cwd=REPO,
                                capture_output=True, text=True)
        actual = result.stdout.strip()
        if result.returncode or actual != item["object"]:
            problems.append({"module": item["module"], "path": path,
                             "required_source": item["source_commit"],
                             "required_object": item["object"], "actual_object": actual})
    world = CONFIG.get("world_scene")
    if not isinstance(world, str) or not world.startswith("res://") or not (ROOT / world[6:]).is_file():
        problems.extend(CONFIG["integration_blockers"][:2])
    icon = CONFIG.get("approved_android_icon")
    if not isinstance(icon, str) or not icon.startswith("res://") or not (ROOT / icon[6:]).is_file():
        problems.append(CONFIG["integration_blockers"][2])
    report = {"status": "BLOCKED" if problems else "READY_FOR_IMPORT",
              "menu_source": CONFIG["menu_source"], "problems": problems}
    (LOGS / "source-compatibility.json").write_text(json.dumps(report, ensure_ascii=False, indent=2))
    print(json.dumps(report, ensure_ascii=False, indent=2), flush=True)
    if problems:
        raise SystemExit("TZ89: compatible sources/world adapter/approved icon are required; no obsolete APK will be exported.")


def stage(destination):
    # Called only after gate. Keep all source modifications in CI staging.
    stage_root = Path(destination).resolve()
    if stage_root == ROOT or ROOT in stage_root.parents or stage_root.exists():
        raise SystemExit("Use a new staging directory outside metro2")
    allowed_stations = set(CONFIG["available_places"]["passenger"])

    def ignore(directory, names):
        parent = Path(directory)
        skipped = {n for n in names if n.startswith(".") or n in {
            "parts", "tests", "tools", "android-prototype", "references", "screenshots"}
                   or n.endswith((".md", ".mp4", ".mov", ".py"))}
        if parent == ROOT / "modules/stations":
            skipped.update(n for n in names if n not in allowed_stations)
        if parent == ROOT / "modules/depots":
            skipped.update(names)
        return skipped

    shutil.copytree(ROOT, stage_root, ignore=ignore)
    # Restore the exact authored GLBs from saved chunks in CI, without an editor.
    for folder in ["assets/v106_lod1", "assets/v106_original/car02", "assets/v106_original/car03",
                   "assets/v106_original/car04", "assets/cab_original_v33"]:
        source = ROOT / folder
        manifest = json.loads((source / "parts/manifest.json").read_text())
        target = stage_root / folder / manifest["filename"]
        target.parent.mkdir(parents=True, exist_ok=True)
        with target.open("wb") as stream:
            for part in manifest["parts"]:
                name = part["name"] if isinstance(part, dict) else part
                stream.write((source / "parts" / name).read_bytes())
        if target.stat().st_size != manifest["size"] or hashlib.sha256(target.read_bytes()).hexdigest() != manifest["sha256"]:
            raise SystemExit("Original model checksum mismatch: " + folder)
    platform = ROOT / "platforms/android"
    shutil.copy2(platform / "project.godot", stage_root / "project.godot")
    shutil.copy2(platform / "export_presets.cfg", stage_root / "export_presets.cfg")
    project = stage_root / "project.godot"
    project.write_text(project.read_text().replace(
        "[application]", "[application]\nconfig/icon=" + json.dumps(CONFIG["approved_android_icon"]), 1))
    (stage_root / "platforms/android/project.godot").unlink(missing_ok=True)
    (stage_root / "platforms/android/export_presets.cfg").unlink(missing_ok=True)
    # Do not advertise absent stations to the line or generate fictitious terminals.
    # The required authored world adapter owns the bounded service contract.
    print("ANDROID_STAGE_READY", stage_root)


if __name__ == "__main__":
    if sys.argv[1:] == ["gate"]:
        gate()
    elif len(sys.argv) == 3 and sys.argv[1] == "stage":
        stage(sys.argv[2])
    else:
        raise SystemExit("Usage: prepare.py gate | stage DESTINATION")
