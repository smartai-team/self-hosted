# Offline packages in Lightweight

The operator chooses the code available for installation. The agent can discover, install, run and remove approved versions in Chat only when **Allow code and project files** is checked for that message. Package support is off when `SAT_MODULE_LIBRARY` is unset.

## Try the included library

1. Review [the example catalog and its sources](example-modules/). Follow the [Lightweight setup](direct.md) and create a local Compose override named `modules.yaml` beside `compose.lightweight.yaml`.

   ```yaml
   services:
     workspace:
       environment:
         SAT_MODULE_LIBRARY: /modules
       volumes:
         - ./docs/example-modules:/modules:ro
   ```

2. Run `docker compose -f compose.lightweight.yaml -f modules.yaml up --build -d`. Keep both files in subsequent Compose commands. For a direct Node installation, set `SAT_MODULE_LIBRARY` to the absolute example directory instead.
3. Enable code and project access for a message and ask the following.

   > List the offline packages. Install Python series 1.0.0 with its dependencies. Run a test using series.summarize([40, 44]) and report the mean and exit code.

   Expect a mean of 42 and exit code 0. The Python example installs `average` as a dependency. To try JavaScript, enable the permission again and ask the following.

   > Install JavaScript series 1.0.0. Import summarize from "/project/series/index.js" in QuickJS. Print summarize([40, 44]).mean and report the result and exit code.

The tools are `sat_list_packages`, `sat_install_package`, `sat_run_with_packages` and `sat_uninstall_package`. The list returns import syntax and installation status for each catalog entry. Run with the exact package names and versions, specifying only additional saved project paths in `files`. The ordinary `sat_run_code` tool sees no installed packages. Removing a dependency disables dependent runs until it is reinstalled.

## Prepare your own catalog

Use a dedicated read-only directory outside the agent workspace, data store and secrets directories. The workspace container user (UID 1000) needs read access. Review the source and its license before approval. Package code can read the files included in a run and print their contents. Tool results go to the selected model provider. Never include credentials.

Copy [catalog.json](example-modules/catalog.json) as a template. Each entry has a language, name, version, dependencies and files. Store each file at `<language>/<name>/<version>/<path>` beneath the library root. Record its exact lowercase SHA-256 digest in the catalog. For example, run `shasum -a 256 docs/example-modules/python/average/1.0.0/average.py` to check the example. Line endings affect the digest. The operator controls the catalog itself. Hashes detect source changes and cannot protect against someone who can replace the catalog.

- Use `python` or `javascript`. Names start with an ASCII letter and contain up to 60 ASCII letters, digits and underscores. Pin three numeric components such as `1.2.0`. Each package may specify up to eight exact same-language dependencies. Missing pins, cycles and conflicting versions fail installation.
- Python supports `name.py` or a directory `name/` with `__init__.py` and other pure Python 3.11 files. JavaScript supports `name.js` or a directory `name/` with `index.js` and other ES modules. Include extensions on relative imports. Only reviewed UTF-8 source files are supported. There is no registry download, lifecycle script, native extension, Node API or CommonJS loader.
- Use a new version for any change. Installation verifies all files before saving the version and its dependencies in a single SQLite transaction. Repeating an unchanged installation is safe. No package code runs during installation. Each execution checks current catalog approval and verifies the stored snapshots against the catalog. Removing an entry blocks its next use. Deleting a source file alone leaves the installed snapshot available. Remove stored copies separately with `sat_uninstall_package`.
- The catalog and installed store each hold up to 100 versions. Each file can have up to 64,000 characters. One installation including dependencies allows 32 files and 224,000 serialized file bytes. A run accepts up to eight requested packages. The [sandbox limits](direct.md#work-with-code) apply to all package files, project inputs and code combined. Avoid project files that shadow a package.
- For compatibility only, libraries without `catalog.json` still permit copying standalone root-level Python modules through `sat_install_module`. Those copies become editable project files without version checks. Keep root-level Python files out of a versioned library. Use `{"packages":[]}` to revoke all catalog entries while keeping legacy installs disabled.

To verify both examples locally with no model or service calls, run `node --test app/packages.test.mjs` after installing the application dependencies.

## Import a reviewed local archive

Operators can add a dependency-free Python wheel or npm tarball with [the offline importer](../tools/import_package.py). Run it on the host with Python 3.10 or later on Linux or macOS. It uses the standard library. It never contacts a registry, runs a package manager, executes package code or installs into the host environment. There is no agent or HTTP endpoint for this operation.

Review the source, provenance and license before approving a release. Get its expected lowercase SHA-256 from a trusted release record. Computing a digest from an untrusted download alone cannot establish trust. Keep license notices and that record separately. The importer copies only source files.

Use an existing versioned library or create an empty directory. Only the operator should have write access to the library and its parent directories. Use a local filesystem and avoid concurrent manual changes. From the repository root, replace the example paths, names and versions and set the two digest variables to your independently verified values.

```sh
mkdir -p "$HOME/sat-modules"
python3 -I -B tools/import_package.py /reviewed/sample-1.0.0-py3-none-any.whl \
  --library "$HOME/sat-modules" --name sample --version 1.0.0 \
  --sha256 "$WHEEL_SHA256"
python3 -I -B tools/import_package.py /reviewed/chartmath-2.1.0.tgz \
  --library "$HOME/sat-modules" --name chartmath --version 2.1.0 \
  --sha256 "$NPM_SHA256"
```

A successful command prints the language, name, version, archive digest and file count. Retain this receipt. The library gets one folder per version and a SHA-256 for each source in `catalog.json`. An exclusive directory lock serializes importer invocations. The catalog is replaced last. Existing versions and source directories cannot be overwritten. If interrupted, inspect the catalog and any unlisted version directory before retrying. Keep an empty catalog with `{"packages":[]}` when revoking the final version.

Mount the **library directory** read-only as `/modules` following the Compose example above, replacing the example directory. Verify that UID 1000 can read it. For direct Node, point `SAT_MODULE_LIBRARY` at the library. The agent still needs project permission to discover, install or run these packages. Ask it to list packages, install the exact approved version and test a known calculation inside the sandbox. A successful import checks packaging and integrity. Runtime compatibility and behavior still require testing.

### Supported archive subset

- **Python** accepts a ZIP wheel with matching `name-version.dist-info` metadata, wheel format 1.0, purelib true and a single `py3-none-any` tag. Use the exact distribution and import name with the same case. Include either `name.py` or `name/__init__.py` and related Python sources. Entry points, dependency declarations, dynamic metadata, data files, binary extensions and complex metadata layouts are unsupported.
- **JavaScript** accepts a single gzip stream in a `.tgz` or `.tar.gz` file containing ordinary tar entries beneath `package/`. Use `package.json` with `"type":"module"`, an `index.js` entry point and relative imports ending in `.js`. Any declared main, module or exports target must be the simple index path. Lifecycle scripts, binaries, dependency installation, bundled modules, scoped names, extended tar headers and alternate entry points are unsupported. Development dependencies are ignored.
- The importer requires exact names and versions under the catalog rules above. Each archive and expanded payload is limited to 1 MiB, with up to 96 members and 64,000 bytes per member, including metadata. The catalog and sandbox limits still apply. Files must be UTF-8. Links, devices, unsafe paths, duplicates and unsupported formats are rejected. Metadata validation cannot detect malicious source or guarantee compatible imports.
- Run `python3 -I -B tools/test_import_package.py -v` with the application's Node dependencies available to test rejection cases and run both synthetic packages in the actual isolated runtimes. No model credentials are needed.
