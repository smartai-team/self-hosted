"""Run with python3 -I -B tools/test_import_package.py from the repository root."""
import gzip
import hashlib
import io
import json
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import unittest
import zipfile


ROOT = Path(__file__).resolve().parent.parent
CLI = ROOT / "tools/import_package.py"
PREFIX = "sample-1.0.0.dist-info/"
INFO = "Wheel-Version: 1.0\nRoot-Is-Purelib: true\nTag: py3-none-any\n"
METADATA = "Metadata-Version: 2.1\nName: sample\nVersion: 1.0.0\n"
PYTHON = b"from .lib import answer\n"
JS = b'export { answer } from "./lib.js";\n'


def wheel(info=INFO, metadata=METADATA, extra=None, link=False, init=PYTHON):
    stream = io.BytesIO()
    with zipfile.ZipFile(stream, "w", zipfile.ZIP_DEFLATED) as archive:
        archive.writestr(PREFIX + "WHEEL", info)
        archive.writestr(PREFIX + "METADATA", metadata)
        archive.writestr(PREFIX + "RECORD", "")
        archive.writestr("sample/__init__.py", init)
        archive.writestr("sample/lib.py", "answer = 42\n")
        if link:
            item = zipfile.ZipInfo("sample/link.py")
            item.external_attr = (stat.S_IFLNK | 0o777) << 16
            archive.writestr(item, "../outside")
        for path, content in (extra or {}).items():
            archive.writestr(path, content)
    return stream.getvalue()


def npm(extra=(), **fields):
    stream = io.BytesIO()
    metadata = {"type": "module", "name": "sample", "version": "1.0.0", **fields}
    with tarfile.open(fileobj=stream, mode="w:gz") as archive:
        for name, content, kind in [
            ("package/package.json", json.dumps(metadata).encode(), tarfile.REGTYPE),
            ("package/index.js", JS, tarfile.REGTYPE),
            ("package/lib.js", b"export const answer = 42;", tarfile.REGTYPE),
            ("package/README.md", b"sample", tarfile.REGTYPE),
            *extra,
        ]:
            header = tarfile.TarInfo(name)
            header.type = kind
            header.size = len(content)
            if kind in (tarfile.SYMTYPE, tarfile.LNKTYPE):
                header.linkname = "../outside"
            archive.addfile(header, io.BytesIO(content))
    return stream.getvalue()


class ImportTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.library = self.root / "modules"
        self.library.mkdir()
        self.catalog = self.library / "catalog.json"

    def run_import(self, data, suffix="whl", *, digest=None, version="1.0.0", success=False):
        path = self.root / ("sample." + suffix)
        path.write_bytes(data)
        before = self.catalog.read_bytes() if self.catalog.exists() else None
        result = subprocess.run([
            sys.executable, "-I", "-B", str(CLI), str(path),
            "--library", str(self.library), "--name", "sample", "--version", version,
            "--sha256", digest or hashlib.sha256(data).hexdigest(),
        ], cwd=self.root, capture_output=True, timeout=10, text=True)
        if success:
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads(result.stdout)["sha256"], hashlib.sha256(data).hexdigest())
        else:
            self.assertEqual(result.returncode, 1)
            self.assertEqual(self.catalog.read_bytes() if self.catalog.exists() else None, before)
        return result.stderr.strip()

    def test_existing_library_and_runtime(self):
        shutil.copytree(ROOT / "docs/example-modules", self.library, dirs_exist_ok=True)
        original = json.loads(self.catalog.read_text())["packages"]
        self.run_import(wheel(), success=True)
        self.run_import(npm(), "tgz", success=True)
        packages = json.loads(self.catalog.read_text())["packages"]
        self.assertEqual(packages[:-2], original)
        for package in packages[-2:]:
            self.assertEqual(len(package["files"]), 2)
            for item in package["files"]:
                path = self.library / package["language"] / "sample/1.0.0" / item["path"]
                self.assertEqual(hashlib.sha256(path.read_bytes()).hexdigest(), item["sha256"])
        self.assertEqual(self.run_import(wheel()), "VERSION_ALREADY_APPROVED")
        # Use the real catalog loader, installer and isolated runtimes on these
        # synthetic test fixtures only. No registry, provider or network calls.
        subprocess.run(["node", "--input-type=module", "--eval", """
import {openWorkspace} from "./app/store.mjs";
import {createSatTools} from "./app/sat-tools.mjs";
import {randomUUID} from "node:crypto";
import assert from "node:assert/strict";
const [root,packages]=process.argv.slice(1);
const ws=openWorkspace(root);
try {
  ws.select("lightweight",0);
  const {run}=ws.admit(randomUUID(),"chat","Test approved packages");
  const {toolkit}=await createSatTools(ws,run,root,undefined,
      new AbortController().signal,undefined,{project:true,packages});
  for (const language of ["python","javascript"]) {
    const pin={name:"sample",version:"1.0.0"};
    const installed=await toolkit.invoke("sat_install_package",{language,...pin});
    const code=installed.packages[0].import+(language==="python"?
      ";print(sample.answer)":";console.log(lib.answer)");
    const result=await toolkit.invoke("sat_run_with_packages",{language,
      packages:[pin],code,files:[]});
    assert.equal(result.exitCode,0,result.stderr);
    assert.equal(result.stdout.trim(),"42");
  }
} finally {ws.close()}
""", str(self.root), str(self.library)], cwd=ROOT, check=True, timeout=30)

    def test_pin_and_bounds(self):
        self.assertEqual(self.run_import(wheel(), digest="0" * 64), "DIGEST_MISMATCH")
        self.assertEqual(self.run_import(wheel(), version="latest"), "INVALID_PIN")
        self.assertEqual(self.run_import(wheel(), version="1.0.1"), "PIN_MISMATCH")
        self.assertEqual(self.run_import(npm(name="other"), "tgz"), "PIN_MISMATCH")
        for data in (b"a" * 1048577, gzip.compress(b"a" * 1048577), npm() + npm()):
            self.run_import(data, "tgz")
        for extra in ({"sample/big.py": "a" * 64001},
                      {f"sample/f{i}.py": "a" * 60000 for i in range(4)},
                      {f"sample/f{i}.py": "a" for i in range(31)}):
            self.run_import(wheel(extra=extra))
        self.assertFalse(list(self.library.iterdir()))

    def test_wheel_rejections(self):
        for data in (wheel(link=True), wheel(info=INFO.replace("true", "false")),
                     wheel(info=INFO.replace("py3-none-any", "cp311-abi3-macosx")),
                     wheel(metadata=METADATA+"Requires-Dist: dep\n")):
            self.run_import(data)
        for path in ("sample/../bad.py", "sample/linux.so", "sample/LIB.py", "sample/.env",
                     "sample/lib.pth", PREFIX + "entry_points.txt", "/outside.py"):
            self.run_import(wheel(extra={path:"no"}))
        self.assertFalse(list(self.library.iterdir()))

    def test_tar_rejections(self):
        for metadata in ({"scripts":{"postinstall":"false"}}, {"dependencies":{"dep":"1.0.0"}},
                         {"type":"commonjs"}, {"bin":"index.js"}):
            self.run_import(npm(**metadata), "tgz")
        for kind in (tarfile.SYMTYPE,tarfile.LNKTYPE,tarfile.FIFOTYPE):
            self.run_import(npm([("package/alias.js", b"", kind)]), "tgz")
        for path in ("package/../outside.js","package/node_modules/a/index.js","package/a.node",
                     "package/index.js","package/file.cjs","package/a\\b.js"):
            self.run_import(npm([(path,b"no",tarfile.REGTYPE)]), "tgz")
        self.assertFalse(list(self.library.iterdir()))

    def test_symlinks_and_catalog_conflicts(self):
        self.catalog.write_bytes(b'{"packages":[]}')
        outside = self.root / "outside"
        outside.mkdir()
        (self.library / "python").symlink_to(outside)
        self.run_import(wheel())
        self.assertFalse(list(outside.iterdir()))
        self.catalog.write_bytes(b'{"packages":[],"packages":[]}')
        self.run_import(npm(), "tgz")
        self.assertFalse((self.library / "javascript").exists())

    def test_reject_ambiguous_layouts(self):
        data = wheel(extra={"sample/lib.py/other.py": "test"})
        self.assertEqual(self.run_import(data), "PATH_COLLISION")
        self.assertFalse(list(self.library.iterdir()))
        data = npm([("package/lib.js/child.js", b"export const n = 2;", tarfile.REGTYPE)])
        self.assertEqual(self.run_import(data, "tgz"), "PATH_COLLISION")
        self.assertFalse(list(self.library.iterdir()))

    def test_existing_unlisted_version_and_catalog_symlink(self):
        outside = self.root / "external.json"
        outside.write_bytes(b'{"packages":[]}')
        self.catalog.symlink_to(outside)
        self.run_import(wheel())
        self.assertTrue(self.catalog.is_symlink())
        self.assertEqual(outside.read_bytes(), b'{"packages":[]}')
        self.catalog.unlink()
        self.catalog.write_bytes(b'{"packages":[]}')
        existing = self.library / "python/sample/1.0.0"
        existing.mkdir(parents=True)
        self.assertEqual(self.run_import(wheel()), "VERSION_PATH_EXISTS")
        self.assertFalse(list(existing.iterdir()))

    def test_no_source_execution(self):
        marker = self.root / "marker"
        source = f"open({str(marker)!r}, 'w').close()"
        self.run_import(wheel(init=source), success=True)
        self.assertFalse(marker.exists())


if __name__ == "__main__":
    unittest.main()
