"""Reproduce the pinned offline Python bundle, verifying core and package release hashes."""
import base64
import concurrent.futures
import hashlib
import io
import json
from pathlib import Path
import tarfile
from urllib.request import urlopen

VERSION = "314.0.8"
CORE_HASH = "74Wq1kXOC+CCEzAfxuRAO701nAcCMLjf8NrwvWpu8S41dVMXwXmLQ05dYB+F4e46AdnGo0oq7YHSVUpHsoarLQ=="
DEST = Path(__file__).resolve().parents[2] / "Packages/HanlinKit/Sources/HLRuntime/Pyodide"


def fetch(url):
    with urlopen(url, timeout=90) as response:
        return response.read()


def main():
    core = fetch(f"https://registry.npmjs.org/pyodide/-/pyodide-{VERSION}.tgz")
    if hashlib.sha512(core).digest() != base64.b64decode(CORE_HASH):
        raise ValueError("Pyodide core integrity mismatch")
    DEST.mkdir(parents=True, exist_ok=True)
    with tarfile.open(fileobj=io.BytesIO(core), mode="r:gz") as archive:
        for name in ("pyodide.mjs", "pyodide.asm.mjs", "pyodide.asm.wasm", "python_stdlib.zip", "pyodide-lock.json"):
            (DEST / name).write_bytes(archive.extractfile("package/" + name).read())
    (DEST / "LICENSE").write_bytes(fetch(f"https://raw.githubusercontent.com/pyodide/pyodide/{VERSION}/LICENSE"))
    lock = json.loads((DEST / "pyodide-lock.json").read_bytes())
    python_version = lock["info"]["python"]
    (DEST / "LICENSE-CPython").write_bytes(fetch(f"https://raw.githubusercontent.com/python/cpython/v{python_version}/LICENSE"))
    packages = lock["packages"]
    required = set()
    todo = ["numpy", "pandas", "matplotlib"]
    while todo:
        key = todo.pop()
        if key not in required:
            required.add(key)
            todo.extend(packages[key]["depends"])

    def install(key):
        item = packages[key]
        path = DEST / item["file_name"]
        if path.exists() and hashlib.sha256(path.read_bytes()).hexdigest() == item["sha256"]:
            return
        data = fetch(f"https://cdn.jsdelivr.net/pyodide/v{VERSION}/full/{path.name}")
        if hashlib.sha256(data).hexdigest() != item["sha256"]:
            raise ValueError(f"{key} integrity mismatch")
        path.write_bytes(data)

    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(install, sorted(required)))


if __name__ == "__main__":
    main()
