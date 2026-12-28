#!/usr/bin/env python3
"""Explicit, CI-only train preparation; no workflow, scene or export on import.

stage() accepts an already restored CURRENT native source project. It copies only
its dependency closure into a separate directory and never edits the input.
build() is for the subsequent authorized conversion task, not tool development.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import posixpath
import re
import shutil
import struct
import subprocess
import tempfile

VERSION = "1.0.0"
HERE = Path(__file__).resolve().parent
TEXT = {".gd", ".tscn", ".tres", ".json", ".gdshader", ".cfg", ".godot"}
RESOURCE = re.compile(r"res://([A-Za-z0-9_./%+@{}-]+)")
FILES = {"plan.res", "prepared_train.gd", "prepared_train.tscn",
         "portable_source.scn", "portable_module.json", "summary.json"}
CONTRACT = "native_construction_then_precompiled_render_plan_v1"
PACKED_CONTRACT = "packed_native_consist_v2"
PACKED_FILES = (FILES - {"plan.res", "prepared_train.gd"}) | {"prepared_consist.scn"}


def _ci() -> None:
    if os.environ.get("GITHUB_ACTIONS") != "true":
        raise RuntimeError("TRAIN_CONVERTER_CI_ONLY")


def _digest(path: Path) -> str:
    hasher = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            hasher.update(block)
    return hasher.hexdigest()


def _name(value: str) -> str:
    if value.startswith("res://"):
        value = value[6:]
    path = PurePosixPath(value)
    if not value or path.is_absolute() or ".." in path.parts or "\\" in value or path.as_posix() != value.rstrip("/"):
        raise ValueError("TRAIN_UNSAFE_RESOURCE_PATH: " + value)
    if any(part in {".git", ".godot", "generated"} for part in path.parts):
        raise ValueError("TRAIN_INPUT_IS_NOT_AN_ORIGINAL_RESOURCE: " + value)
    return path.as_posix()


def _atomic(path: Path, payload: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as stream:
        temporary = Path(stream.name)
        stream.write(payload)
    temporary.replace(path)


def _json(path: Path, value: dict) -> None:
    _atomic(path, (json.dumps(value, ensure_ascii=False, indent=2) + "\n").encode())


def _payload(project: Path, name: str) -> bytes:
    path = project / name
    if path.is_file():
        if not path.resolve().is_relative_to(project):
            raise ValueError("TRAIN_SYMLINK_ESCAPES_SOURCE: " + name)
        return path.read_bytes()
    # Native CI may supply multipart models before restoration. Restore only
    # this requested model in memory, proving each part and the original whole.
    manifest_path = path.parent / "parts/manifest.json"
    if path.suffix != ".glb" or not manifest_path.is_file():
        raise FileNotFoundError("TRAIN_RESOURCE_MISSING; restore the native source first: " + name)
    manifest = json.loads(manifest_path.read_text())
    if manifest.get("filename") != path.name:
        raise ValueError("TRAIN_MODEL_MANIFEST_TARGET_CONFLICT: " + name)
    data = bytearray()
    for part in manifest["parts"]:
        part_name = part["name"]
        if PurePosixPath(part_name).name != part_name:
            raise ValueError("TRAIN_UNSAFE_MODEL_PART")
        part_path = manifest_path.parent / part_name
        if not part_path.resolve().is_relative_to(project):
            raise ValueError("TRAIN_MODEL_PART_ESCAPES_SOURCE")
        block = part_path.read_bytes()
        if len(block) != part["size"] or hashlib.sha256(block).hexdigest() != part["sha256"]:
            raise ValueError("TRAIN_MODEL_PART_HASH_CONFLICT: " + part_name)
        data.extend(block)
    if len(data) != manifest["size"] or hashlib.sha256(data).hexdigest() != manifest["sha256"]:
        raise ValueError("TRAIN_MODEL_HASH_CONFLICT: " + name)
    return bytes(data)


def _compact_glb(payload: bytes) -> tuple[bytes, int]:
    """Deduplicate identical bufferView payloads; keep node/accessor indices.

    Unsupported extensions/container forms pass through unchanged. No mesh
    simplification, image decode, animation rewrite or external fetch occurs.
    """
    if len(payload) < 20 or payload[:4] != b"glTF":
        raise ValueError("TRAIN_INVALID_GLB")
    magic, version, length = struct.unpack_from("<4sII", payload)
    if version != 2 or length != len(payload):
        raise ValueError("TRAIN_INVALID_GLB_LENGTH")
    chunks = []
    position = 12
    while position < length:
        size, kind = struct.unpack_from("<I4s", payload, position)
        position += 8
        if position + size > length or size % 4:
            raise ValueError("TRAIN_INVALID_GLB_CHUNK")
        chunks.append((kind, payload[position:position + size]))
        position += size
    if len(chunks) != 2 or chunks[0][0] != b"JSON" or chunks[1][0] != b"BIN\0":
        return payload, 0
    document = json.loads(chunks[0][1])
    # An extension may store unlisted offsets into BIN. Never reinterpret it.
    if document.get("extensionsUsed") or len(document.get("buffers", [])) != 1 or document["buffers"][0].get("uri"):
        return payload, 0
    blob = chunks[1][1]
    packed = bytearray()
    known = {}
    removed = 0
    for view in document.get("bufferViews", []):
        if view.get("buffer", 0) != 0:
            return payload, 0
        start = int(view.get("byteOffset", 0))
        size = int(view["byteLength"])
        if start < 0 or size < 0 or start + size > len(blob):
            raise ValueError("TRAIN_INVALID_GLB_BUFFER_VIEW")
        block = blob[start:start + size]
        key = (hashlib.sha256(block).digest(), size, view.get("target"), view.get("byteStride"))
        if key in known:
            offset = known[key]
            if packed[offset:offset + size] != block:
                raise ValueError("TRAIN_BUFFER_IDENTITY_CONFLICT")
            removed += 1
        else:
            packed.extend(b"\0" * (-len(packed) % 4))
            offset = len(packed)
            packed.extend(block)
            known[key] = offset
        view["byteOffset"] = offset
    if not removed:
        return payload, 0
    packed.extend(b"\0" * (-len(packed) % 4))
    document["buffers"][0]["byteLength"] = len(packed)
    encoded = json.dumps(document, ensure_ascii=False, separators=(",", ":")).encode()
    encoded += b" " * (-len(encoded) % 4)
    result = struct.pack("<4sII", magic, version, 28 + len(encoded) + len(packed))
    result += struct.pack("<I4s", len(encoded), b"JSON") + encoded
    result += struct.pack("<I4s", len(packed), b"BIN\0") + packed
    return (result, removed) if len(result) < len(payload) else (payload, 0)


def _external_model_resources(payload: bytes, name: str) -> list[str]:
    if len(payload) < 20 or payload[:4] != b"glTF":
        return []
    size, kind = struct.unpack_from("<I4s", payload, 12)
    if kind != b"JSON" or size + 20 > len(payload):
        raise ValueError("TRAIN_INVALID_GLB_JSON")
    document = json.loads(payload[20:20 + size])
    result = []
    for entry in document.get("images", []) + document.get("buffers", []):
        uri = entry.get("uri", "")
        if not uri or uri.startswith("data:"):
            continue
        if ":" in uri or uri.startswith("/") or "\\" in uri:
            raise ValueError("TRAIN_EXTERNAL_MODEL_URI_REQUIRES_LOCAL_SOURCE: " + uri)
        result.append(_name(posixpath.normpath(str(PurePosixPath(name).parent / uri))))
    return result


def stage(source_project: Path, destination: Path, source_scene: str,
          source_commit: str, profile: Path | None = None,
          dependencies: list[str] | None = None) -> dict:
    _ci()
    source_project = source_project.resolve(strict=True)
    destination = destination.resolve()
    if destination == source_project or destination.is_relative_to(source_project) or source_project.is_relative_to(destination):
        raise ValueError("TRAIN_OUTPUT_OVERLAPS_SOURCE")
    if destination.exists() and any(destination.iterdir()):
        raise ValueError("TRAIN_STAGE_REQUIRES_EMPTY_DESTINATION")
    if not re.fullmatch(r"[0-9a-f]{40}", source_commit):
        raise ValueError("TRAIN_EXPLICIT_SOURCE_COMMIT_REQUIRED")
    scene_name = _name(source_scene)
    if not scene_name.endswith(".tscn"):
        raise ValueError("TRAIN_EXPLICIT_NATIVE_TSCN_REQUIRED")
    settings = json.loads((profile or HERE / "profile.json").read_text())
    if settings.get("schema") != 1 or not re.fullmatch(r"[a-z0-9_-]+", settings.get("module_id", "")):
        raise ValueError("TRAIN_PROFILE_INVALID")
    if float(settings.get("chunk_metres", 0)) <= 0 or not 3 <= int(settings.get("max_vertices", 0)) <= 60000:
        raise ValueError("TRAIN_GEOMETRY_LIMITS_INVALID")
    if int(settings.get("minimum_batch_surfaces", 0)) < 2 or int(settings.get("instance_minimum", 0)) < 2:
        raise ValueError("TRAIN_BATCH_THRESHOLDS_INVALID")
    contract = settings.get("loader_contract",CONTRACT)
    if contract not in (CONTRACT,PACKED_CONTRACT):
        raise ValueError("TRAIN_UNKNOWN_LOADER_CONTRACT")
    version = "2.0.0" if contract == PACKED_CONTRACT else VERSION
    destination.mkdir(parents=True, exist_ok=True)
    inputs = {}
    originals = {}
    changes = {}
    pending = [scene_name, "project.godot"]
    if not str(settings.get("adapter", "")).startswith("res://tools/train_converter/"):
        pending.append(_name(settings["adapter"]))
    pending.extend(_name(path) for path in settings.get("functional_sources", []))
    declared = [_name(path) for path in (dependencies or [])]
    pending.extend(declared)
    done = set()
    dynamic = set()
    # The adapter's own dependencies are copied as source, with its siblings.
    converter_prefix = "tools/train_converter/"
    for path in sorted(HERE.iterdir()):
        if path.name == "packed_route.gd" and contract == CONTRACT:
            continue
        if path.is_file() and path.suffix in {".gd", ".json", ".py"}:
            name = converter_prefix + path.name
            data = path.read_bytes()
            _atomic(destination / name, data)
            inputs[name] = hashlib.sha256(data).hexdigest()
    while pending:
        name = _name(pending.pop())
        if name in done:
            continue
        done.add(name)
        original_path = source_project / name
        if original_path.is_dir():
            for path in sorted(original_path.rglob("*")):
                if path.is_file() and ".godot" not in path.parts and "parts" not in path.parts and path.suffix not in {".md", ".pyc", ".uid"}:
                    pending.append(path.relative_to(source_project).as_posix())
            continue
        data = _payload(source_project, name)
        originals[name] = hashlib.sha256(data).hexdigest()
        if name.endswith(".glb"):
            pending.extend(_external_model_resources(data, name))
            data, removed = _compact_glb(data)
            if removed:
                changes[name] = {"identical_buffer_views": removed, "bytes_after": len(data)}
        if Path(name).suffix in TEXT:
            text = data.decode("utf-8")
            if name == "project.godot":
                # This is a compilation project, never a new playable game.
                text = re.sub(r"^run/main_scene=.*\n?", "", text, flags=re.M)
                text = re.sub(r"^\[autoload\]\n.*?(?=^\[|\Z)", "", text, flags=re.M | re.S)
            if name == "scripts/v106_four_cars_preview.gd" and settings.get("idle_doors", True):
                old = 'const DOOR_SYSTEM = preload("res://scripts/v33_door_controller.gd")'
                if text.count(old) != 1:
                    raise ValueError("TRAIN_DOOR_FACTORY_SOURCE_CONFLICT")
                text = text.replace(old, 'const DOOR_SYSTEM = preload("res://tools/train_converter/idle_doors.gd")', 1)
                # The child script still extends this untouched native class.
                pending.append("scripts/v33_door_controller.gd")
                changes[name] = {"idle_door_factory": True}
            data = text.encode()
            for match in RESOURCE.findall(text):
                if match.startswith(converter_prefix):
                    continue
                if any(token in match for token in ("%", "{", "}")):
                    dynamic.add(match)
                    continue
                pending.append(match)
        _atomic(destination / name, data)
        # Godot owns generated .import changes. Its INPUT sidecar still enters
        # the source fingerprint; only editable source bytes enter runtime checks.
        if not name.endswith(".import"):
            inputs[name] = hashlib.sha256(data).hexdigest()
        sidecar = original_path.with_name(original_path.name + ".import")
        if sidecar.is_file():
            sidecar_name = name + ".import"
            original = sidecar.read_bytes()
            originals[sidecar_name] = hashlib.sha256(original).hexdigest()
            _atomic(destination / sidecar_name, original)
    unresolved = [value for value in sorted(dynamic)
                  if not any(value.split("%", 1)[0].split("{", 1)[0].startswith(path.rstrip("/") + "/") for path in declared)]
    if unresolved:
        raise ValueError("TRAIN_DYNAMIC_RESOURCES_REQUIRE_EXPLICIT_DEPENDENCY: " + ", ".join(unresolved))
    native = (destination / scene_name).read_text()
    if 'script = ExtResource(' not in native:
        raise ValueError("TRAIN_SCENE_REQUIRES_EXPLICIT_ADAPTER")
    settings["source_scene"] = "res://" + scene_name
    if contract == CONTRACT:
        settings["source_commit"] = source_commit
    config_name = converter_prefix + "request_profile.json"
    _json(destination / config_name, settings)
    inputs[config_name] = _digest(destination / config_name)
    identity = {"engine": "Godot-4.3", "converter": version, "module_id": settings["module_id"],
                "source_scene": scene_name, "loader_contract": contract,
                "inputs": dict(sorted(inputs.items())), "original_inputs": dict(sorted(originals.items()))}
    if contract == CONTRACT:
        identity["source_commit"] = source_commit
    source_key = hashlib.sha256(json.dumps(identity, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
    request = {"schema": 1, "version": version, "loader_contract": contract, "module_id": settings["module_id"],
               "source_scene": "res://" + scene_name, "source_commit": source_commit,
               "source_key": source_key, "config": "res://" + config_name,
               "inputs": dict(sorted(inputs.items())), "original_inputs": dict(sorted(originals.items())),
               "staged_changes": changes}
    _json(destination / "train_conversion.json", request)
    return request


def prepared_scene(project: Path) -> str | None:
    """Integration selector: validates receipt AND current staged source identity."""
    try:
        request = json.loads((project / "train_conversion.json").read_text())
        module = request["module_id"]
        if not re.fullmatch(r"[a-z0-9_-]+", module):
            return None
        folder = project / "generated/trains" / module
        receipt = json.loads((folder / "receipt.json").read_text())
        contract = request.get("loader_contract", CONTRACT)
        if contract not in (CONTRACT,PACKED_CONTRACT):
            return None
        packed = contract == PACKED_CONTRACT
        if (receipt.get("schema") != (2 if packed else 1)
                or receipt.get("version") != ("2.0.0" if packed else VERSION)
                or receipt.get("source_key") != request["source_key"]
                or not re.fullmatch(r"[0-9a-f]{40}",receipt.get("source_commit",""))
                or (not packed and receipt["source_commit"] != request["source_commit"])
                or receipt.get("source_scene") != request["source_scene"]
                or receipt.get("module_id") != module
                or receipt.get("loader_contract") != contract
                or set(receipt.get("files", {})) != (PACKED_FILES if packed else FILES)):
            return None
        for name, digest in request["inputs"].items():
            if _digest(project / _name(name)) != digest:
                return None
        for name, digest in receipt["files"].items():
            if _digest(folder / name) != digest:
                return None
        expected = f"res://generated/trains/{module}/prepared_train.tscn"
        return expected if receipt.get("scene") == expected else None
    except (OSError, ValueError, KeyError, TypeError):
        return None


def build(project: Path, godot: str, display_compiler: bool = False) -> str:
    _ci()
    project = project.resolve(strict=True)
    cached = prepared_scene(project)
    if cached:
        return cached
    # A cache restored for a changed request may contain a previous derivative.
    # Remove only its known output files before Godot sees the compile project.
    request = json.loads((project / "train_conversion.json").read_text())
    module = request["module_id"]
    if not re.fullmatch(r"[a-z0-9_-]+",module):
        raise ValueError("TRAIN_PROFILE_INVALID")
    output = project / "generated/trains" / module
    for name in FILES | PACKED_FILES | {"receipt.json"}:
        (output / name).unlink(missing_ok=True)
    version = subprocess.check_output([godot, "--version"], text=True).strip()
    if not version.startswith("4.3."):
        raise RuntimeError("TRAIN_CONVERTER_REQUIRES_GODOT_4_3")
    # Mandatory resource import only; no main scene, export, diagnostic build or
    # test scene. This command is NOT run during development of this tool.
    subprocess.run([godot, "--headless", "--path", str(project), "--editor", "--import", "--quit"], check=True)
    compiler = [godot, "--path", str(project), "--audio-driver", "Dummy",
                "--script", "res://tools/train_converter/prebuild.gd"]
    if display_compiler:
        # Godot 4.3 PrimitiveMesh needs the existing software GL/Xvfb backend.
        compiler[1:1] = ["--rendering-method", "gl_compatibility"]
    else:
        compiler.insert(1, "--headless")
    subprocess.run(compiler, check=True)
    result = prepared_scene(project)
    if result is None:
        raise RuntimeError("TRAIN_PREPARED_RECEIPT_MISSING_OR_CONFLICTING")
    return result


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    staging = commands.add_parser("stage")
    staging.add_argument("--source-project", type=Path, required=True)
    staging.add_argument("--output", type=Path, required=True)
    staging.add_argument("--source-scene", required=True)
    staging.add_argument("--source-commit", required=True)
    staging.add_argument("--profile", type=Path)
    staging.add_argument("--dependency", action="append", default=[])
    building = commands.add_parser("build")
    building.add_argument("--project", type=Path, required=True)
    building.add_argument("--godot", default="godot")
    building.add_argument("--display-compiler", action="store_true")
    selecting = commands.add_parser("receipt")
    selecting.add_argument("--project", type=Path, required=True)
    args = parser.parse_args()
    if args.command == "stage":
        request = stage(args.source_project, args.output, args.source_scene,
                        args.source_commit, args.profile, args.dependency)
        print(json.dumps({"module_id": request["module_id"], "source_key": request["source_key"]}))
    elif args.command == "build":
        print(build(args.project, args.godot, args.display_compiler))
    else:
        result = prepared_scene(args.project)
        if result is None:
            raise SystemExit("TRAIN_PREPARED_UNAVAILABLE")
        print(result)


if __name__ == "__main__":
    main()
