"""Assemble the Godot 4.3 Android plugin with the official template classes."""
import io
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

root = Path(sys.argv[1]).resolve()
source_zip = Path(sys.argv[2]).resolve()
source = Path(__file__).parent
android = root / 'android'
build = android / 'build'
build.mkdir(parents=True, exist_ok=True)
plugins = android / 'plugins'
plugins.mkdir(exist_ok=True)
with zipfile.ZipFile(source_zip) as template:
    template.extractall(build)
if not (build / 'build.gradle').exists():
    raise RuntimeError('Android template build.gradle missing')
(android / '.build_version').write_text('4.3.stable\n')
(build / '.gdignore').touch()
(plugins / '.gdignore').touch()
(build / 'gradlew').chmod(0o755)
archives = sorted(build.rglob('*.aar'))
with tempfile.TemporaryDirectory() as working:
    working = Path(working)
    classpath = working / 'godot-classes.jar'
    class_file = 'org/godotengine/godot/plugin/GodotPlugin.class'
    for archive in archives:
        with zipfile.ZipFile(archive) as aar:
            if 'classes.jar' not in aar.namelist():
                continue
            data = aar.read('classes.jar')
            with zipfile.ZipFile(io.BytesIO(data)) as jar:
                if class_file in jar.namelist():
                    classpath.write_bytes(data)
                    break
    if not classpath.is_file():
        raise RuntimeError('Template does not contain Godot Android plugin classes')
    output = working / 'classes'
    output.mkdir()
    platform = Path(os.environ['ANDROID_HOME']) / 'platforms/android-34/android.jar'
    subprocess.run(['javac','--release','8','-cp',os.pathsep.join(map(str,[platform,classpath])),
                    '-encoding','UTF-8','-d',str(output),str(source/'MetroReport.java')],check=True)
    jar = working/'classes.jar'
    subprocess.run(['jar','--create','--file',str(jar),'-C',str(output),'.'],check=True)
    with zipfile.ZipFile(plugins/'MetroReport.aar','w',zipfile.ZIP_DEFLATED) as package:
        package.write(jar,'classes.jar')
        package.write(source/'AndroidManifest.xml','AndroidManifest.xml')

(plugins/'MetroReport.gdap').write_text(
    '[config]\nname="MetroReport"\nbinary_type="local"\nbinary="MetroReport.aar"\n')
