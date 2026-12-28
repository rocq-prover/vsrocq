# Development

This page is intended for software developers who wish to contribute to VsRocq.
Specifically, this page provides information on how to build, test and release the project.
See the [architecture document](./ARCHITECTURE.md) for more information on the code itself.

## Language server

### Building

#### With opam

You need an opam switch with OCaml 4.14 or newer, active in your shell (see `opam env`).
To use an existing switch, skip step 1, which creates a dedicated one.

1. (Optional) Create a switch for VsRocq development and activate it:

   ```shell
   # Any name and OCaml version work, as long as OCaml is 4.14 or newer.
   opam switch create vsrocq-dev 4.14.4
   eval $(opam env)
   ```

2. From the root of the repository, install the dependencies of the language
   server, Rocq included:

   ```shell
   # Naming rocq-core makes opam pick Rocq 9 rather than Coq 8.x.
   # --with-test adds what the test suite needs.
   opam install ./language-server --deps-only --with-test rocq-core
   opam install rocq-core
   ```

3. Generate the `dune` files, which depend on the installed Rocq version:

   ```shell
   make -C language-server dune-files
   ```

4. Build the server:

   ```shell
   cd language-server
   dune build
   # Prints the Rocq and OCaml versions the server was built with.
   _build/install/default/bin/vsrocqtop -v
   ```

   On Windows, set `ROCQLIB` to the output of `rocq -where` before running a
   server from `_build`. Otherwise, it cannot find Rocq's library.

5. Run the tests, still from `language-server`:

   ```shell
   make test
   ```

#### With nix

It suffices to run the following command to do a full developer build of the language server:

```
nix develop .#vsrocq-language-server -c bash -c "cd language-server && dune build"
```

#### Building with a local Rocq development

To build the language server against a local version of Rocq, use Rocq's own dune build.
When VsRocq is cloned inside the Rocq repository, dune links it to the Rocq libraries built from that repository instead of the ones installed in your switch.
Run the following steps from the root of the Rocq repository.

1. Clone VsRocq inside the Rocq repository:

   ```shell
   git clone https://github.com/rocq-prover/vsrocq
   ```

   To keep Rocq's `git status` clean, add `vsrocq/` to `.git/info/exclude`.

2. Build Rocq following
   [Rocq's build system documentation](https://github.com/rocq-prover/rocq/blob/master/dev/doc/build-system.dune.md)
   (don't forget to install [Rocq's dependencies](https://github.com/rocq-prover/rocq/blob/master/INSTALL.md)),
   for example with:

   ```shell
   make world
   ```

   This also builds Rocq's standard library, which the server loads at startup.

3. Install the server's dependencies other than Rocq, as listed in
   `vsrocq/language-server/vsrocq-language-server.opam`:

   ```shell
   opam install yojson jsonrpc 'lsp<1.29' sel ppx_blob ppx_sexp_conv \
     ppx_deriving sexplib ppx_yojson_conv ppx_import ppx_optcomp \
     memprof-limits result ppx_inline_test ppx_assert bechamel
   ```

   Do not use `opam install --deps-only` here, because it would install Rocq
   from opam, conflicting with your local one.

4. Generate the server's `dune` files:

   ```shell
   dune exec -- make -C vsrocq/language-server dune-files
   ```

   The generated files depend on the Rocq version, which the Makefile reads
   from the Rocq found on `PATH`. `dune exec` puts the Rocq you built first on
   `PATH` for this command. Without this step, `dune build vsrocq/language-server`
   succeeds but does not build `vsrocqtop`.

5. Build the server:

   ```shell
   dune build vsrocq/language-server
   ```
6. (Optional) Check the Rocq and OCaml versions the server was built with:

   ```shell
   _build/install/default/bin/vsrocqtop -v
   ```

The server is now ready to use but you need to make sure to set your editor's client to run
`_build/install/default/bin/vsrocqtop` from the Rocq repository, using the absolute path.
For example, in VS Code, set `vsrocq.path` to that path, then run **Developer: Reload Window**.

Whenever you make changes to Rocq, you need to rebuild both Rocq and the server (neither `make world` nor a plain `dune build` rebuilds the server).

```shell
make world
dune build vsrocq/language-server
```

Finally, do not run `make clean` in `vsrocq/language-server`, because it also runs `dune clean`,
which removes Rocq's whole `_build`.

## Client

The client is the VSCode extension in itself. Apart from the usual [VSCode](https://code.visualstudio.com/api) lingo, we develop two web apps that are used within separate panels in the extension and are specific to Rocq, namely the goal-view-ui and the search-view-ui.

### Design pattern for the web apps

Both of the two Rocq exclusive panels are react apps. We use the [atomic design pattern](https://atomicdesign.bradfrost.com/table-of-contents/) and the [VSCode webview UI toolkit](https://github.com/microsoft/vscode-webview-ui-toolkit).

### Building

* Make sure you have up to date `npm` and `node.js`. For example, at the time of writing this guide, `node.js` version 19.0.1
* From the client folder run `npm install` which will ensure all dependencies are installed for the extension and the web apps.
* Still from the client folder, run `npm run build --workspaces` to build the extension and all the sub-web apps.
* To package the extension run `npm run package`
* To make an installable `.vsx` package, `npx vsce package`.
  This package can be installed locally in any code workspace or all (not recommended, as it can overwrite an existing
  globally installed vsx `code --install-extension vsrocq-*.vsix`)
* For publishing to VSCode market place use the [vsce tool](https://code.visualstudio.com/api/working-with-extensions/publishing-extension)

### Debugging

You can debug the web apps independently. From the client folder just run `npm run start -w goal-view-ui` or `npm run start -w search-ui`. This will launch the corresponding web app in local development server. You can then access it through your usual browser or the VSCode browser.

Note that both the apps can also be built independently through the `npm run build -w goal-view-ui` or `npm run build -w search-ui` commands.

To launch the extension in debug mode, assuming you have built the language server:

1. From a shell where the switch's environment is active, open the `client`
   folder with `code .`. Close other VS Code windows first, otherwise `code`
   reuses their environment. With nix, run `nix develop .#vsrocq-client -c code .`
   instead.
2. Press F5 (**Run Extension**). A second VS Code window opens with your build of
   the extension.
3. In that window, set `vsrocq.path` to the absolute path of the server you
   built, `<repository>/language-server/_build/install/default/bin/vsrocqtop`.

## E2E tests

From the client folder run `npm test`. To pass arguments to the language
server you can use the `VSROCQARGS` env variable, e.g.

```shell
VSROCQARGS='-vsrocq-d all' npm test
```
Remember that if the language server fails to initialize, the log is not
displayed in the output panel as usual, but rather written to a file named
like `/tmp/vsrocq_init_log.xxx`.

By default the tests run `language-server/_build/install/default/bin/vsrocqtop`.
To run them on another server, set `VSROCQPATH` to its binary.

## Release process

To release a new version of VsRocq, create a new commit (and PR) with the following changes:

1. First make sure to bump the version number in the four following files:
    - `flake.nix`: look for the first `version` key
    - `client/package.json`: look for the `version` key
    - `client/package-lock.json`: look for the top level `version` key and the `version` key in package `vsrocq`
    - `language-server/vsrocqtop/lspManager.ml`: look for the `server_info` let-definition

2. Add an entry to `client/src/utilities/versionRequirements.json`, mapping the new extension version to the minimum language server version it requires.
   Then run `npm run gen-compat-doc` in `client/` to regenerate `docs/compatibility.md`, and commit both files.
   CI fails if the generated file is out of date, or if the new version has no entry.

3. Open the PR, wait for approval, and merge it with a merge commit (not squash or rebase).

4. Create a signed tag on the merge commit of the release PR. Version semantics are `v2.#.#` (ex: `v2.2.2`).
   The tag name must start with `v` (because the release workflow only runs for tags matching `v*.*.*`).
```shell
    git tag -s v2.X.Y -m "release 2.X.Y"
    # To tag a specific commit instead:
    # git tag -s v2.X.Y -m "release 2.X.Y" <commit-hash>
```

5. Push the tag. This will automatically launch a workflow to generate the release.
```shell
    git push origin v2.X.Y
```

6. Once the CI has run, a **draft** release will be automatically created. Open it and edit the change log to your liking.
Finally, light a candle, do a little prayer and click release !

7. Publishing the release on Github fires the `cd.yml` job that, in turn, opens a PR on the [opam repository](https://github.com/ocaml/opam-repository).
   Wait for the opam maintainers to merge it.

8. Once the opam package is published, run the `publish-extension.yml` workflow manually from the Actions tab (in Github) to publish the extension on the VsCode marketplace and on Open VSX (used by VsCodium).
   In "Use workflow from", select the release tag, not `main`, and uncheck "Make this a pre-release ?", which is checked by default.

## CI update

The version of nixpkgs used in the CI is pinned by flake, to update it to current nixpkgs-unstable, do
```shell
nix flake update
```

## CI/CD pipeline for release process

The CI pipeline (```ci.yml```) handles creating the draft release (with a tarball archive) when a tag is pushed. This is done in the ```create-release``` job.

The CD pipeline (```cd.yml```) automatically publishes the release to opam once the draft is released. Don't forget to fill out the change log
appropriately before hitting release. If it is a pre-release, the pipeline will publish to ```rocq-prover/opam``` instead of ```opam/opam-repository```.

There are two manual pipelines:
- ```publish-server.yml``` allows to publish a release on opam manually (if the automatic pipeline goes wrong). The user only need to give the tag (with the correct version semantics) and specify if it is a release or pre-release.
- ```publish-extension.yml``` handles publishing the extension on the vscode market place as well as vscodium. **This is always done manually because the opam release process might take some time. The extensions should only be published once the package is on opam.**
