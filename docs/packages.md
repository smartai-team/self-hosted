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
