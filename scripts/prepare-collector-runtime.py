#!/usr/bin/env python3
"""Bundle the verified universal CPython runtime without running its installer."""

import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

VERSION = "3.14.2"
MINOR = "3.14"
DIGEST = "fc98ed71cd7b76d1ac19a31ef1641d177854ebec54413ffe3666767ead77ebb7"
PREFIX = f"/Library/Frameworks/Python.framework/Versions/{MINOR}/"
ROOT = Path(__file__).resolve().parents[1]


def run(*args):
    subprocess.run(args, check=True)


def verify(path):
    with path.open("rb") as stream:
        digest = hashlib.sha256()
        while block := stream.read(1024 * 1024):
            digest.update(block)
    if digest.hexdigest() != DIGEST:
        raise ValueError("Unexpected CPython installer digest")


def prepare(destination):
    cache = ROOT / ".build" / "collector-runtime"
    cache.mkdir(parents=True, exist_ok=True)
    installer = cache / f"python-{VERSION}.pkg"
    if not installer.is_file():
        with tempfile.NamedTemporaryFile(dir=cache) as file:
            run("curl", "--fail", "--silent", "--show-error", "--location", "--proto", "=https", "--max-time", "180",
                f"https://www.python.org/ftp/python/{VERSION}/python-{VERSION}-macos11.pkg", "-o", file.name)
            verify(Path(file.name))
            shutil.copyfile(file.name, installer)
    verify(installer)
    with tempfile.TemporaryDirectory(dir=cache) as directory:
        expanded = Path(directory) / "package"
        run("pkgutil", "--expand-full", str(installer), str(expanded))
        framework = expanded / "Python_Framework.pkg" / "Payload" / "Versions" / MINOR
        destination.mkdir(parents=True)
        (destination / "bin").mkdir()
        (destination / "lib").mkdir()
        shutil.copy2(framework / "Python", destination / "Python")
        # Use the Python executable itself. The standard bin launcher delegates to Python.app.
        shutil.copy2(framework / "Resources/Python.app/Contents/MacOS/Python", destination / "bin" / f"python{MINOR}")
        for library in (framework / "lib").glob("*.dylib"):
            shutil.copy2(library, destination / "lib" / library.name, follow_symlinks=False)
        shutil.copytree(framework / "lib" / f"python{MINOR}", destination / "lib" / f"python{MINOR}",
                        ignore=shutil.ignore_patterns("__pycache__", "test", "tests", "_test*", "idlelib", "tkinter",
                                                      "_tkinter*", "site-packages", "ensurepip", "turtledemo", "config-*"))
    code = [destination / "Python", destination / "bin" / f"python{MINOR}"]
    code.extend(path for path in destination.glob("lib/*.dylib") if not path.is_symlink())
    code.extend(destination.glob(f"lib/python{MINOR}/lib-dynload/*.so"))
    for binary in code:
        output = subprocess.check_output(["otool", "-L", str(binary)], text=True)
        dependencies = sorted(set(re.findall(r"^\s+(" + re.escape(PREFIX) + r"\S+)\s", output, flags=re.M)))
        changes = []
        for dependency in dependencies:
            actual = destination / dependency.removeprefix(PREFIX)
            if not actual.exists():
                raise ValueError(f"Unbundled Python dependency: {actual.name}")
            replacement = "@loader_path/" + os.path.relpath(actual, binary.parent)
            if actual == binary:
                changes.extend(("-id", "@rpath/" + binary.name))
            else:
                changes.extend(("-change", dependency, replacement))
        if changes:
            run("install_name_tool", *changes, str(binary))
        run("codesign", "--force", "--sign", "-", str(binary))
    with (destination / "roots.pem").open("w") as pem:
        subprocess.run(["security", "find-certificate", "-a", "-p",
                        "/System/Library/Keychains/SystemRootCertificates.keychain"], stdout=pem, check=True)
    run("lipo", str(destination / "bin" / f"python{MINOR}"), "-verify_arch", "arm64", "x86_64")
    run("lipo", str(destination / "Python"), "-verify_arch", "arm64", "x86_64")
    subprocess.run([str(destination / "bin" / f"python{MINOR}"), "-sSPB", "-c",
                    "import sqlite3, ssl; from compression import zstd; assert zstd.decompress(zstd.compress(b'Luma')) == b'Luma'"],
                   env={"PYTHONHOME": str(destination), "SSL_CERT_FILE": str(destination / "roots.pem")}, check=True)


if __name__ == "__main__":
    prepare(Path(sys.argv[1]).resolve())
