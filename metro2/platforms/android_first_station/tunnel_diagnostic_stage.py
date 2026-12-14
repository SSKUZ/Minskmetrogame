"""CI-only reduction of staged TZ96 to native tunnel diagnostic APK.
Run AFTER native tunnel prebuild/finalize; never alter original modules."""
from pathlib import Path
import shutil
import re
root = Path("build/tz92")
assert (root/"modules/line/prebuilt/tunnels.json").is_file()
for relative in ("modules/stations","modules/depots","modules/trains","modules/startup_main_menu",
                 "modules/passengers","assets","audio","viewers","integration"):
    shutil.rmtree(root/relative,ignore_errors=True)
# Keep actual line-tunnel, route path, build budget, static store and embedded archives.\n# Original LinePath requires its authored depot profile script.\nprofile = root/"scripts/depot/route_profile.gd"\nassert profile.is_file()\nfor item in (root/"scripts").iterdir():\n    if item.name != "depot":\n        if item.is_dir(): shutil.rmtree(item)\n        else: item.unlink()\nfor item in (root/"scripts/depot").iterdir():\n    if item.name != "route_profile.gd": item.unlink()
platform = root/"platforms/android_first_station"
for item in platform.iterdir():
    if item.name not in ("tunnel_diagnostic.gd","route_path.gd"):
        if item.is_dir(): shutil.rmtree(item)
        else: item.unlink()
# Other unused scripts are excluded, not edited; the original tunnel script remains intact.
for item in (root/"modules/line").iterdir():
    if item.is_file() and item.name not in ("line_tunnel.gd","line_path.gd","build_budget.gd",
                                              "static_resource_store.gd","route_layout.json"):
        item.unlink()
# The original LineTunnel preloads world_geometry.gd. Preserve its source.
(root/"platforms/android_first_station/tunnel_diagnostic.tscn").write_text(
    '[gd_scene load_steps=2 format=3]\n'
    '[ext_resource type="Script" path="res://platforms/android_first_station/tunnel_diagnostic.gd" id="1"]\n'
    '[node name="TunnelDiagnostic" type="Node3D"]\nscript = ExtResource("1")\n')
(platform/'diagnostic_icon.svg').write_text('<svg xmlns="http://www.w3.org/2000/svg" width="128" height="128"><rect width="128" height="128" fill="#184060"/></svg>')
project = root/"project.godot"
text = project.read_text()
text = re.sub(r'config/icon="[^"]*"', 'config/icon="res://platforms/android_first_station/diagnostic_icon.svg"',text)
text = text.replace('res://platforms/android_first_station/main.tscn',
                    'res://platforms/android_first_station/tunnel_diagnostic.tscn')
project.write_text(text)
preset = root/"export_presets.cfg"
text = preset.read_text()
text = re.sub(r'launcher_icons/[^=]+="[^"]*"',
              lambda m: m.group(0).split("=")[0]+'=""',text)
text = re.sub(r'version/name="[^"]*"','version/name="0.96-tunnel-diagnostic"',text)
text = re.sub(r'package/unique_name="[^"]*"','package/unique_name="by.sskuz.minskmetro2.tunneldiagnostic"',text)
preset.write_text(text)
print("TUNNEL_DIAGNOSTIC_STAGED: native LineTunnel and route resources only")
