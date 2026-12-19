"""Call the actual in-process updater against GitHub without installing anything."""
import ctypes
import hashlib
import json
from pathlib import Path
import re
import sys
import tempfile


def detect_baseline_version() -> str:
    app_model = Path(__file__).resolve().parent.parent / "lib" / "app_model.dart"
    text = app_model.read_text(encoding="utf-8")
    match = re.search(r"static\s+const\s+baseline\s*=\s*'(\d+\.\d+\.\d+(?:\+win\.\d+)?)'", text)
    if not match:
        raise RuntimeError(f"Could not detect baseline core version from {app_model}")
    return match.group(1)


if len(sys.argv) < 3:
    print("Usage: verify_release.py <kazenlo_native.dll> <reference_avenroute.exe> [expected_version]")
    sys.exit(2)

dll, reference = map(lambda item: Path(item).resolve(), sys.argv[1:3])
bundled = detect_baseline_version()
build = (Path(__file__).resolve().parent.parent / 'build-windows.ps1').read_text(encoding='utf-8')
expected_version = sys.argv[3] if len(sys.argv) >= 4 else re.search(
    r"\$coreVersion\s*=\s*'(\d+\.\d+\.\d+)'", build
).group(1)

native = ctypes.CDLL(str(dll))
native.kazenlo_release.argtypes = [ctypes.c_char_p]
native.kazenlo_release.restype = ctypes.c_void_p
native.kazenlo_free.argtypes = [ctypes.c_void_p]
native.kazenlo_free.restype = None


def stage(version, folder):
    payload = json.dumps({"version": version, "directory": str(folder)}).encode()
    pointer = native.kazenlo_release(payload)
    try:
        result = json.loads(ctypes.string_at(pointer))
    finally:
        native.kazenlo_free(pointer)
    if "error" in result:
        raise AssertionError(result["error"])
    return result["value"]


with tempfile.TemporaryDirectory(prefix="kazenlo-update-") as folder:
    pinned = stage(bundled, folder)
    assert pinned == {"available": False, "version": expected_version}, pinned
    up_to_date = stage(expected_version, folder)
    assert up_to_date == {"available": False, "version": expected_version}, (
        f"Expected up-to-date for {expected_version}, got {up_to_date}"
    )
    candidate = stage("0.0.0", folder)
    assert candidate["available"] and candidate["version"] == expected_version, (
        f"Expected update to {expected_version}, got {candidate}"
    )
    assert (
        hashlib.sha256(Path(candidate["path"]).read_bytes()).digest()
        == hashlib.sha256(reference.read_bytes()).digest()
    ), "Downloaded binary SHA-256 did not match reference binary"
    assert hashlib.sha256(Path(candidate["path"]).with_name("wintun.dll").read_bytes()).digest() == (
        hashlib.sha256(reference.with_name("wintun.dll").read_bytes()).digest()
    ), "Downloaded Wintun SHA-256 did not match reference driver"
    print(
        f"PASS: GitHub release check (v{expected_version}), actual download, SHA-256, Windows x64 extraction"
    )
