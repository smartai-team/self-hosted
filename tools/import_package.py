"""Approve one explicitly pinned, dependency-free local archive for SAT.

This operator utility never installs, imports, compiles or extracts package code.
Run with python3 -I on a trusted, operator-owned library directory.
"""

import argparse
import fcntl
import hashlib
import io
import json
import os
from pathlib import Path
import re
import stat
import tarfile
import tempfile
import zipfile
import zlib


LIMIT = 1024 * 1024
NAME = r"[a-zA-Z][a-zA-Z0-9_]{0,59}"
VERSION = r"[0-9]{1,8}\.[0-9]{1,8}\.[0-9]{1,8}"
DIGEST = r"[a-f0-9]{64}"
SEGMENT = r"[A-Za-z0-9_-][A-Za-z0-9._-]*"


def require(valid, reason="INVALID_PACKAGE"):
    if not valid:
        raise ValueError(reason)


def read_regular(path):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as stream:
        info = os.fstat(fd)
        require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1, "EXPECTED_REGULAR_FILE")
        data = stream.read(LIMIT + 1)
        require(len(data) <= LIMIT, "FILE_TOO_LARGE")
        return data


def path_ok(path):
    parts = path.split("/")
    return (len(path) <= 180 and len(parts) <= 8 and
            all(re.fullmatch(SEGMENT, part) for part in parts))


def unique(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, "DUPLICATE_JSON_KEY")
        result[key] = value
    return result


def parse_json(raw):
    return json.loads(raw.decode("utf-8"), object_pairs_hook=unique,
                      parse_constant=lambda _: require(False, "INVALID_JSON"))


def wheel_entries(archive):
    with zipfile.ZipFile(io.BytesIO(archive)) as wheel:
        entries = wheel.infolist()
        require(len(entries) <= 96 and sum(e.file_size for e in entries) <= LIMIT,
                "ARCHIVE_TOO_LARGE")
        for item in entries:
            require(item.orig_filename == item.filename, "INVALID_PATH")
            require(item.compress_type in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED)
                    and not item.flag_bits & 1, "UNSUPPORTED_ZIP")
            kind = stat.S_IFMT(item.external_attr >> 16)
            require(kind in (0, stat.S_IFDIR if item.is_dir() else stat.S_IFREG),
                    "UNSUPPORTED_MEMBER")
            require(item.file_size <= 64000, "MEMBER_TOO_LARGE")
            data = wheel.read(item)
            require(len(data) == item.file_size, "INVALID_ZIP_SIZE")
            yield item.filename, item.is_dir(), data


def npm_entries(archive):
    # Bound the entire expanded stream, including padding and metadata. Decode
    # one ordinary tar header at a time, never following extension records.
    decoder = zlib.decompressobj(16 + zlib.MAX_WBITS)
    tar = decoder.decompress(archive, LIMIT + 1)
    require(len(tar) <= LIMIT, "ARCHIVE_TOO_LARGE")
    require(decoder.eof and not decoder.unused_data and len(tar) % 512 == 0,
            "INVALID_GZIP")
    offset = 0
    while offset < len(tar):
        block = tar[offset:offset + 512]
        if not any(block):
            require(len(tar) - offset >= 1024 and not any(tar[offset:]), "INVALID_TAR_END")
            return
        header = tarfile.TarInfo.frombuf(block, "utf-8", "strict")
        require(header.type in (tarfile.REGTYPE, tarfile.AREGTYPE, tarfile.DIRTYPE)
                and not header.linkname, "UNSUPPORTED_MEMBER")
        size = header.size
        offset += 512
        require(0 <= size <= 64000 and offset + size <= len(tar), "MEMBER_TOO_LARGE")
        yield header.name, header.isdir(), tar[offset:offset + size]
        offset += ((size + 511) // 512) * 512
    raise ValueError("INVALID_TAR_END")


def collect(entries):
    seen = set()
    files = {}
    for path, directory, data in entries:
        if directory:
            path = path.removesuffix("/")
            require(not data, "INVALID_DIRECTORY")
        require(path_ok(path), "INVALID_PATH")
        require(path.lower() not in seen, "DUPLICATE_PATH")
        seen.add(path.lower())
        require(len(seen) <= 96, "TOO_MANY_MEMBERS")
        if not directory:
            require(b"\0" not in data, "EXPECTED_TEXT")
            data.decode("utf-8", "strict")
            files[path] = data
    # Stop ambiguous layouts before creating any library directories.
    regular = {path.lower() for path in files}
    for path in seen:
        for parent in Path(path).parents:
            require(str(parent) not in regular, "PATH_COLLISION")
    return files


def headers(data):
    # Only simple, unambiguous wheel metadata is supported.
    result = {}
    for line in data.decode("utf-8").replace("\r\n", "\n").split("\n"):
        if not line:
            break
        key, separator, value = line.partition(":")
        require(separator and re.fullmatch("[A-Za-z0-9-]+", key), "INVALID_HEADERS")
        result.setdefault(key.lower(), []).append(value.strip())
    return result


def python_sources(archive, name, version):
    files = collect(wheel_entries(archive))
    prefix = name + "-" + version + ".dist-info/"
    require(prefix + "WHEEL" in files and prefix + "METADATA" in files, "PIN_MISMATCH")
    wheel = headers(files.pop(prefix + "WHEEL"))
    metadata = headers(files.pop(prefix + "METADATA"))
    require(wheel.get("root-is-purelib") == ["true"] and
            wheel.get("tag") == ["py3-none-any"] and
            wheel.get("wheel-version") == ["1.0"], "EXPECTED_PURE_WHEEL")
    require(metadata.get("name") == [name] and metadata.get("version") == [version],
            "PIN_MISMATCH")
    require("requires-dist" not in metadata and "dynamic" not in metadata,
            "UNSUPPORTED_DEPENDENCIES")
    sources = {}
    for path, raw in files.items():
        if path.startswith(prefix):
            require(re.fullmatch(r"RECORD|top_level\.txt|(?:licenses/)?(?:LICENSE|NOTICE)(?:\.[a-z]+)?",
                                 path[len(prefix):]), "UNSUPPORTED_METADATA")
            continue
        require(path.endswith(".py") and (path == name + ".py" or path.startswith(name + "/")),
                "UNSUPPORTED_WHEEL_FILE")
        sources[path] = raw
    require(set(sources) == {name + ".py"} or
            (name + "/__init__.py" in sources and name + ".py" not in sources),
            "INVALID_WHEEL_LAYOUT")
    return sources


def javascript_sources(archive, name, version):
    files = collect(npm_entries(archive))
    require("package/package.json" in files, "MISSING_PACKAGE_JSON")
    package = parse_json(files.pop("package/package.json"))
    require(isinstance(package, dict) and package.get("name") == name and package.get("version") == version, "PIN_MISMATCH")
    require(package.get("type") == "module" and
            all(package.get(k, "index.js") in ("index.js", "./index.js")
                for k in ("main", "module", "exports")), "EXPECTED_ES_MODULE")
    forbidden = {"scripts", "bin", "gypfile", "dependencies", "optionalDependencies",
                 "peerDependencies", "bundleDependencies", "bundledDependencies",
                 "imports", "workspaces"}
    require(not forbidden.intersection(package), "UNSUPPORTED_NPM_METADATA")
    sources = {}
    for path, raw in files.items():
        if re.fullmatch(r"package/(LICENSE|LICENCE|NOTICE|README|CHANGELOG)(\.(md|txt))?",
                        path, re.IGNORECASE):
            continue
        require(path.startswith("package/") and path.endswith(".js") and
                "node_modules" not in path.lower().split("/"), "UNSUPPORTED_NPM_FILE")
        sources[name + "/" + path[len("package/"):]] = raw
    require(name + "/index.js" in sources, "MISSING_INDEX")
    return sources


def manifest(language, name, version, sources):
    require(1 <= len(sources) <= 32, "PACKAGE_FILE_LIMIT")
    files = []
    size = 0
    for path, raw in sorted(sources.items()):
        require(path_ok(path), "INVALID_PATH")
        serialized = json.dumps({"path": path, "text": raw.decode("utf-8")},
                                ensure_ascii=False, separators=(",", ":"))
        size += len(serialized.encode("utf-8")) + 1
        files.append({"path": path, "sha256": hashlib.sha256(raw).hexdigest()})
    require(size <= 224000, "PACKAGE_INPUT_LIMIT")
    return dict(language=language, name=name, version=version, dependencies=[], files=files)


def pin(item):
    require(re.fullmatch(NAME, item["name"]) and re.fullmatch(VERSION, item["version"]),
            "INVALID_PIN")
    return item["name"].lower(), item["version"]


def catalog_bytes(catalog, added):
    require(isinstance(catalog, dict) and set(catalog) == {"packages"} and isinstance(catalog["packages"], list),
            "INVALID_CATALOG")
    entries = [*catalog["packages"], added]
    require(len(entries) <= 100, "CATALOG_FULL")
    keys = set()
    for pkg in entries:
        require(set(pkg) == set(added) and pkg["language"] in ("python", "javascript"),
                "INVALID_PACKAGE")
        key = (pkg["language"], *pin(pkg))
        require(key not in keys, "VERSION_ALREADY_APPROVED")
        keys.add(key)
        deps = pkg["dependencies"]
        require(isinstance(deps, list) and len(deps) <= 8, "INVALID_DEPENDENCIES")
        for dep in deps:
            require(set(dep) == {"name", "version"})
            pin(dep)
        files = pkg["files"]
        require(isinstance(files, list) and 1 <= len(files) <= 32)
        paths = set()
        for item in files:
            require(set(item) == {"path", "sha256"} and path_ok(item["path"]) and
                    re.fullmatch(DIGEST, item["sha256"]), "INVALID_CATALOG_FILE")
            require(item["path"] not in paths, "DUPLICATE_PATH")
            paths.add(item["path"])
        ext = ".py" if pkg["language"] == "python" else ".js"
        prefix = pkg["name"] + "/"
        main = prefix + ("__init__.py" if ext == ".py" else "index.js")
        require(paths == {pkg["name"] + ext} or
                (main in paths and all(p.startswith(prefix) and p.endswith(ext) for p in paths)),
                "INVALID_PACKAGE_LAYOUT")
    raw = (json.dumps({"packages": entries}, indent=2) + "\n").encode()
    require(len(raw) <= LIMIT, "CATALOG_TOO_LARGE")
    return raw


def publish(root, package, sources):
    # Cooperating operator invocations serialize on the directory itself.
    # The approved catalog appears last, never pointing to partial sources.
    lock = os.open(root, os.O_DIRECTORY | os.O_RDONLY | os.O_NOFOLLOW)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        target = root / "catalog.json"
        try:
            catalog = parse_json(read_regular(target))
        except FileNotFoundError:
            require(not any(root.iterdir()), "EXPECTED_EMPTY_OR_VERSIONED_LIBRARY")
            catalog = {"packages": []}
        raw = catalog_bytes(catalog, package)
        parent = root
        for part in (package["language"], package["name"]):
            parent = parent / part
            parent.mkdir(exist_ok=True)
            require(stat.S_ISDIR(parent.lstat().st_mode), "UNSAFE_LIBRARY_DIRECTORY")
        destination = parent / package["version"]
        require(not os.path.lexists(destination), "VERSION_PATH_EXISTS")
        with tempfile.TemporaryDirectory(dir=root) as tmp:
            staged = Path(tmp) / "sources"
            for path, data in sources.items():
                output = staged / path
                output.parent.mkdir(parents=True, exist_ok=True)
                with output.open("xb") as stream:
                    stream.write(data)
            updated = Path(tmp) / "catalog.json"
            updated.write_bytes(raw)
            staged.rename(destination)
            os.replace(updated, target)
    finally:
        os.close(lock)


def approve(archive, library, name, version, sha256):
    require(re.fullmatch(NAME, name) and re.fullmatch(VERSION, version) and
            re.fullmatch(DIGEST, sha256), "INVALID_PIN")
    data = read_regular(archive)
    require(hashlib.sha256(data).hexdigest() == sha256, "DIGEST_MISMATCH")
    if archive.suffix == ".whl":
        language = "python"
        sources = python_sources(data, name, version)
    else:
        require(archive.name.endswith((".tgz", ".tar.gz")), "EXPECTED_WHEEL_OR_TGZ")
        language = "javascript"
        sources = javascript_sources(data, name, version)
    package = manifest(language, name, version, sources)
    publish(library, package, sources)
    return dict(language=language, name=name, version=version, sha256=sha256,
                files=len(sources))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--library", type=Path, required=True)
    for flag in ("--name", "--version", "--sha256"):
        parser.add_argument(flag, required=True)
    try:
        print(json.dumps(approve(**vars(parser.parse_args()))))
    except Exception as error:
        reason = str(error) if type(error) is ValueError else ""
        parser.exit(1, (reason if re.fullmatch("[A-Z_]+", reason) else "IMPORT_FAILED") + "\n")
