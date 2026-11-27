# vsrocq on the web (wasm_of_ocaml)

This branch builds the vsrocq language server with
[wasm_of_ocaml](https://github.com/ocsigen/js_of_ocaml), and adds a
`browser` entry to the extension, so that VsRocq runs in VS Code for the web
(vscode.dev).

The extension does not bundle Rocq. Rocq and the language server compiled
to WebAssembly come from an opam switch, a trimmed copy of which is
published as static files (e.g. on GitHub Pages); the setting
`vsrocq.web.root` points to it.

## Overview

```
opam switch                         published root (static files)
  rocq-runtime, rocq-core  ──────►   lib/coq/**.vo, plugins .cma, META,
  rocq-web, zarith_stubs_js          findlib.conf, the wasm server,
  vsrocq-language-server(-web)       manifest.json
          vsrocq-make-web-root              │ fetch (CORS)
                                            ▼
VS Code for the web: extension (dist/web) ─► Web Worker (bootstrap.js,
                                              worker.js, lazyfs.js, server)
```

- **The libraries, plugins and `.vo` files are those of the native Rocq.**
  The bytecode of the Rocq libraries works with 31-bit integers (the
  implementation of `Uint63` is chosen at run time), so the wasm programs
  link the installed libraries, and plugins (`.cma`) are loaded with
  `Dynlink` (wasm_of_ocaml compiles their bytecode at load time). A `.vo`
  containing an integer that does not fit in 31 bits fails to load with
  `input_value: integer too large`.
- **No threads, no processes.** Rocq runs in the worker's only thread; there
  is no proof delegation. Interruption is cooperative (see below).
- **Files.** In the worker, the published files are created as lazy files
  of the pseudo filesystem of the runtime, at the prefix of the original
  switch, so the paths compiled in the programs (`findlib.conf`, Rocq's
  coqlib) work unchanged. They exist and can be listed without being
  fetched; they are fetched when read (synchronous XHR), except the ones
  needed at startup, which are prefetched in parallel. Other files live in
  memory.

## Packages

| Package | Where | Content |
|---|---|---|
| `zarith_stubs_js` | [janestreet/zarith_stubs_js](https://github.com/janestreet/zarith_stubs_js), `master` (the wasm support is not released yet) | The C primitives of Zarith for wasm_of_ocaml (on JavaScript `BigInt`), so that the unmodified `zarith` can be linked, and plugins compiled against it loaded |
| `rocq-web` | Rocq, `web/` | `rocq-web.stubs` (single-threaded `Thread`, `Unix.getpid`), `lib/rocq-web/rocq_c.bc.wasm.js` (`rocq c`) and `rocq_dep.bc.wasm.js` (`rocq dep`) |
| `vsrocq-language-server` | `language-server/` | Now also installs `dm.web`, the implementation of dm for the web |
| `vsrocq-language-server-web` | `web/` | `lib/vsrocq-language-server-web/`: the wasm server, `worker.js`, `runner.js`, `lazyfs.js`, `node-bridge.js`; `bin/vsrocq-make-web-root` |

## Changes upstream

These are separate PRs. Until they are merged, use these branches.

- **Rocq**, branch `web` of [gares/coq](https://github.com/gares/coq/tree/web),
  [rocq-prover/rocq#22875](https://github.com/rocq-prover/rocq/pull/22875):
  - `Uint63`: the implementation is selected at run time (`Sys.int_size`),
    and on 31 bits it also accepts the immediates of native `.vo` files. In
    native code the test is a constant: the functions are still inlined.
  - `kernel/byterun/rocq_wasm.wat`: the kernel primitives used at
    initialization time (the VM is not available);
  - `CObj` no longer inspects a boxed float for `size_of_double`;
  - `Control.set_interrupt_poll`, a hook polled by `check_for_interrupt`;
  - plugins mask their hashes with `0x3FFFFFFF`; the cached hash of universe
    levels is truncated to 30 bits, as `KerName.make` already does;
  - `canonical_path_name` and `rocq dep` compute absolute paths without
    `chdir`, which is not available in workers;
  - the `rocq-web` package: `rocq c` (which does not make bytecode for the
    VM by default) and `rocq dep`, and `rocq-web.host`, the interface of
    the programs with their JavaScript host (`globalThis.rocqWebInit`): it
    mounts an in-memory device for the files of the root under node, and
    reads the files written by `rocq c`.
- **wasm_of_ocaml** (js_of_ocaml): merged on master,
  [ocsigen/js_of_ocaml#2642](https://github.com/ocsigen/js_of_ocaml/pull/2642),
  [#2644](https://github.com/ocsigen/js_of_ocaml/pull/2644) and
  [#2645](https://github.com/ocsigen/js_of_ocaml/pull/2645); open, the
  pseudo filesystem of
  [#2658](https://github.com/ocsigen/js_of_ocaml/pull/2658);
  all of them backported on 6.5.0 in
  [`web-6.5`](https://github.com/gares/js_of_ocaml/tree/web-6.5):
  - `Tail_call.instructions` is tail-recursive: compiling a large plugin
    at run time overflowed the stack of a browser worker;
  - outside of node, the runtime has an in-memory filesystem, with lazy
    files (`globalThis.jsoo_create_file(name, {load, size})`, or
    `globalThis.jsoo_fs_tmp` before the program is loaded), reads the
    command line from `globalThis.scriptArgs` (as the JavaScript runtime
    does), and reports the exit code to `globalThis.quit`.
- **sel** [v0.10.0](https://github.com/gares/sel/releases/tag/v0.10.0)
  ([gares/sel#19](https://github.com/gares/sel/pull/19),
  [#21](https://github.com/gares/sel/pull/21)), released, in opam: the system
  agnostic part is the virtual library `sel.core` (module `Sel_core`), whose
  system events are an extension point (`Sel_core.System_event`). It has two
  implementations: `sel`, the Unix one with the API of v0.8 (`Sel` includes
  `Sel_core` and the Unix events, `Sel.On.line`…), and `sel.js`, which
  provides a backend and a driver (`Sel_js.run`) handling the events from
  the JavaScript event loop. Also adds the non-blocking
  `pop_ready`/`wait_ready`.
- **Elpi**, [LPCIC/elpi#511](https://github.com/LPCIC/elpi/pull/511),
  merged, not released; its commit `3ede43fd` is on v4.1.1: the indexing depth
  of the inputs of builtin predicates is `2^30-1` instead of `max_int`.
  It is part of the compiled programs that rocq-elpi stores in `.vo`
  files, so native `.vo` files using Elpi (Elpi's apps, Hierarchy Builder,
  hence mathcomp) could not be read with 31-bit integers.
- **micromega-plugin**
  ([rocq-community/micromega-plugin#12](https://github.com/rocq-community/micromega-plugin/pull/12),
  branch `wasm-hash-mask`): in `src/persistent_cache.ml`, hashes are masked with
  `0x3FFFFFFF` instead of `0x7FFFFFFF`, and `pcache_version` is bumped
  (the plugin used to be part of Rocq, where the same change is made). The
  constant `0x7FFFFFFF` does not fit in 31 bits, so the plugin (needed by
  mathcomp) could not be loaded.

### Changes in vsrocq

- the libraries shared by `vsrocqtop` and the web server (dm, dm.web, the
  server) use `sel.core` (`Sel_core`); the native code (`dm/native`,
  `vsrocqtop`, the tests) uses `sel` (`Sel`), as before; the web server
  links `sel.js` and runs the events with `Sel_js.run`.
- `ProverThread` and `DelegationManager` are virtual
  modules, `dm/native` (threads, memprof-limits, processes) and `dm/web`
  (Rocq runs synchronously and polls for interruptions through
  `Control.set_interrupt_poll`; no delegation, the delegation settings
  fall back to `CheckProofsInMaster`).
- LspManager is a library with a pluggable input and output.
- The memory limit is in megabytes (4GB does not fit in 31 bits).
- `web/`: the web server and its JavaScript glue, the root maker.
- LspManager keeps the URI of the documents (it rebuilt `file:` URIs).
- `client/`: the `browser` entry.
- The web server, like `rocq c` in `rocq-web`, allows plugins whose
  bytecode declares external primitives (`Dynlink.allow_unsafe_modules`):
  bytecode `Dynlink` refuses them by default, native `Dynlink` does not
  check. atdgen-runtime, needed by rocq-elpi, declares one.

## Building the switch

You need binaryen ≥ 119 (`wasm-opt`) and node ≥ 22.

```sh
opam switch create vsrocq-wasm 5.4.1
eval $(opam env --switch=vsrocq-wasm --set-switch)
opam pin add -n wasm_of_ocaml-compiler.6.5.0 "git+https://github.com/gares/js_of_ocaml.git#web-6.5"
opam pin add -n zarith_stubs_js "git+https://github.com/janestreet/zarith_stubs_js.git#master"
for p in rocq-runtime rocq-core rocq-web; do opam pin add -n $p "git+https://github.com/gares/coq.git#web"; done
opam pin add -n vsrocq-language-server ./language-server
opam pin add -n vsrocq-language-server-web ./web
opam install vsrocq-language-server-web rocq-web
```

For libraries beyond Corelib (Stdlib, mathcomp, Iris, ...), add the Rocq
opam repositories to the switch (its Rocq is a development version), the
patched Elpi and micromega-plugin, then install them:

```sh
opam repo add rocq-released https://rocq-prover.org/opam/released --this-switch
opam repo add rocq-core-dev https://rocq-prover.org/opam/core-dev --this-switch
opam repo add rocq-extra-dev https://rocq-prover.org/opam/extra-dev --this-switch
opam pin add -n elpi.4.1.1 "git+https://github.com/LPCIC/elpi.git#3ede43fd2a05e997a4e5cb04861d63e69d75854e"
opam pin add -n rocq-micromega-plugin.dev "git+https://github.com/rocq-community/micromega-plugin.git#wasm-hash-mask"
# stdpp 1.13.0 and Iris 4.5.0 do not build with the Rocq of rocq#22875
opam pin add -n rocq-stdpp.dev "git+https://gitlab.mpi-sws.org/iris/stdpp.git#master"
opam pin add -n rocq-iris.dev "git+https://gitlab.mpi-sws.org/iris/iris.git#master"
opam install rocq-mathcomp-analysis rocq-iris
```

`web/test/rocq-c/run.sh` then checks that they load.

`.github/workflows/web-root.yml` does the same on GitHub Actions and
publishes the root on GitHub Pages.

## Running

**Under node**, the server speaks LSP on stdio, like `vsrocqtop`:

```sh
L=$OPAM_SWITCH_PREFIX/lib/vsrocq-language-server-web
node $L/node-bridge.js $L/vsrocq_web.bc.wasm.js -coqlib $(rocq c -where) -bytecode-compiler no
R=$OPAM_SWITCH_PREFIX/lib/rocq-web
node $R/rocq_c.bc.wasm.js -bytecode-compiler no -coqlib $(rocq c -where) file.v
node $R/rocq_dep.bc.wasm.js -coqlib $(rocq c -where) file.v
```

**In a browser**:

```sh
vsrocq-make-web-root /tmp/root     # a trimmed copy of the switch, 43 MB
```

`vsrocq-make-web-root` (`web/make-web-root/`, written in OCaml and linked
with Rocq, since it reads and writes `.vo` files) also:

- warns about the `.vo` and `.cma` files that contain an integer that does
  not fit in 31 bits, which cannot be loaded (see "Known limitations"),
  and lists them in `manifest.json` (`unloadable`). `--strict` makes them
  an error;
- with `--strip-opaques`, removes the opaque proofs (the bodies of the
  constants ended by `Qed`) from the `.vo` files. `Print` of such a
  constant then fails, and `Print Assumptions` reports the proofs it
  cannot read. See [docs/web-roots.md](docs/web-roots.md);
- with `--compress`, publishes the `.vo`, `.cma` and `.cmo` files
  compressed with gzip (`Foo.voz`, `Foo.cmaz`), which `lazyfs.js`
  decompresses when it fetches them (in `manifest.json`, their entry in
  `files` is `[size, md5, compressed size]`, the others `[size, md5]`);
- updates the root if the output directory is one already: it writes only
  the files whose content, or form (`--compress`, `--level`), changed, and
  removes the files which are no longer in the switch. For the switch above
  it takes 1.3 s when nothing changed, 66 s from scratch with
  `--compress`.

For the switch with Stdlib, mathcomp-analysis and Iris the published root
is 398 MB, 313 MB with `--strip-opaques`, 213 MB with `--compress`, and
156 MB with both.

- `web/test/`: the LSP smoke test in a page (`serve.py` serves the root
  like GitHub Pages, with CORS only, and the page cross-origin isolated).
- `web/test/rocq-c/run.sh`: compiles small files using Elpi, Hierarchy
  Builder, mathcomp, mathcomp-analysis and Iris with the wasm `rocq c`,
  under node, and checks their output. A file is skipped when its library
  is not installed in the switch.
- `client/test-web/`: the extension in VS Code for the web
  (`@vscode/test-web --headless`), on a root served on port 8001: a smoke
  test, and the compilation of a small project. Their folders set
  continuous mode: in manual mode, the default, only the errors found
  while parsing (e.g. a missing library) are reported until you step.

## Trying it as a user

The extension is not on the Marketplace in this form, and no `.vsix` is
involved: VS Code for the web loads an extension from a folder served over
HTTP(S) (`client/`, whose `package.json` has the `browser` entry). You need:

1. **The extension, built**:

   ```sh
   cd client && npm install && npm run build --workspaces && npm run build:web
   ```

2. **A root**, the URL of a directory containing `manifest.json`, served
   with `Access-Control-Allow-Origin: *`. Either:
   - locally: `vsrocq-make-web-root ~/vsrocq-root`, then
     `python3 web/test/serve.py web/test ~/vsrocq-root`. The root is
     `http://127.0.0.1:8001/`; port 8000 serves the test page, which you
     don't need here;
   - on GitHub Pages: push this branch to a GitHub repository, set
     *Settings → Pages → Source* to *GitHub Actions*, and run the workflow
     *Publish the web opam root* (Actions tab). The root is
     `https://<owner>.github.io/<repo>/rocq-dev/`.

3. **VS Code for the web with the extension**, either:
   - **locally** (this is what the tests do):

     ```sh
     npx @vscode/test-web --coi --browser=chromium \
       --extensionDevelopmentPath=$PWD/client /path/to/a/folder/of/v/files
     ```

     A browser opens on VS Code for the web, with that folder as its
     workspace;
   - **on vscode.dev** (not tested yet; see
     [Test your web extension in vscode.dev](https://code.visualstudio.com/api/extension-guides/web-extensions#test-your-web-extension-in-vscode.dev)):
     serve `client/` over HTTPS with a `Cross-Origin-Resource-Policy:
     cross-origin` header (vscode.dev is cross-origin isolated, and the
     extension starts a worker from that origin). With
     [mkcert](https://github.com/FiloSottile/mkcert):

     ```sh
     mkcert -install && mkcert localhost      # localhost.pem, localhost-key.pem
     cd client
     echo '{"headers":[{"source":"**/*","headers":[{"key":"Cross-Origin-Resource-Policy","value":"cross-origin"}]}]}' > serve.json
     npx serve --cors -l 5000 --ssl-cert ../localhost.pem --ssl-key ../localhost-key.pem
     ```

     Open <https://vscode.dev/?vscode-coi>, run **Developer: Install
     Extension From Location...**, and give it `https://localhost:5000`.
     Open a folder (or a GitHub repository) containing `.v` files. The
     browser may ask for permission to access the local network
     (`localhost`).

4. **Open a folder that sets `vsrocq.web.root`.** The usual setup is a Rocq
   project that commits the root in its `.vscode/settings.json` (as
   `client/test-web/workspace` does):

   ```json
   {
     "vsrocq.web.root": "https://<owner>.github.io/<repo>/rocq-dev/"
   }
   ```

   - In **desktop VS Code**, with the VsRocq extension of this branch
     installed as usual, nothing changes: the desktop extension ignores
     `vsrocq.web.root` and runs the `vsrocqtop` of your opam switch
     (`vsrocq.path`), with the libraries installed there. Unless
     `"vsrocq.useWasm": true`: then it uses the server of the root,
     compiled to WebAssembly, as in the browser, and nothing needs to be
     installed. `client/web/node-server.js` (in the `.vsix`), run by the
     node of VS Code, downloads the server of the root in the storage of
     the extension and runs it in a worker thread
     (`client/web/node-worker.js`). There the files of the computer are
     the real ones, except below the prefix of the root, where the program
     mounts an in-memory device (`rocq-web.host`) in which the `lazyfs.js`
     of the root creates the files of the root, fetched when Rocq reads
     them (its synchronous XHR is implemented with `Atomics.wait` while the
     main thread fetches). It is slower than `vsrocqtop`.
   - In **VS Code for the web**, the same folder (for example the GitHub
     repository opened at `https://vscode.dev/github/<owner>/<repo>?vscode-coi`)
     uses the root: Rocq, its libraries and plugins all come from there. The
     `.v` and `.vo` files of the folder are visible to Rocq, and
     **Rocq: Compile the project (WebAssembly)** builds the `.vo` files (see "The
     workspace" below). If VS Code opens the folder in Restricted Mode,
     trust it: the extension does not declare support for untrusted
     workspaces.

   The project must be compatible with the Rocq of the root: the root
   provides only what was installed in its switch (here Rocq's Corelib, no
   Stdlib or other libraries). A project that needs more publishes its own
   root, from a switch with those packages installed.

   A root can also be set for all folders in the user settings. Then open a
   `.v` file. The "VsRocq" output channel says which root is used.
   `vsrocq.web.debug` logs the fetched files in the browser console. The
   extension starts in manual mode: step with Alt+↓, or set
   `"vsrocq.proof.mode": 1` for continuous checking.

`?vscode-coi` (or `--coi` for `@vscode/test-web`) makes the page
cross-origin isolated, which interruption needs (see below).

## The workspace

In VS Code for the web:

- the project files (`_RocqProject`, `_CoqProject`), `.v` and `.vo` files
  of the workspace are mirrored in the file system of the server, at the
  path of their URI, and kept up to date: a document can `Require` the
  compiled files of its project;
- **Rocq: Compile the project (WebAssembly)** reads `_RocqProject` (or
  `_CoqProject`) at the root of the workspace, runs `rocq dep`, then
  `rocq c` on the files whose `.vo` is missing or out of date, in
  dependency order, each in a fresh worker (`runner.js`). The `.vo` files
  are written in the workspace (with a GitHub repository, as uncommitted
  changes), the output goes to the "Rocq Compile" channel. The open Rocq
  documents are then reset, so that they use the new `.vo` files.
  In desktop VS Code with `vsrocq.useWasm`, the same command runs the
  `rocq dep` and `rocq c` of the root in node processes
  (`client/web/node-server.js --run`), on the files of the computer: the
  `.vo` files are written next to the `.v` files.

## Interruption

Rocq calls `Control.check_for_interrupt` all over reduction and tactic
execution; every 1000 calls the web `ProverThread` polls an `Int32` in a
`SharedArrayBuffer`, and the deadline of `try_run ~timeout`. While Rocq
computes the worker processes no message, so the client sets the flag with
`Atomics.store` when it sends `prover/interrupt` or edits a document; the
worker clears it when it receives a message while idle. Rocq then raises
`Sys.Break`, reported as an interruption.

`SharedArrayBuffer` needs cross-origin isolation: in vscode.dev, add
`?vscode-coi` to the URL. Without it Rocq can't be interrupted.

## Known limitations and issues

- **No `vm_compute`/`native_compute`.** The server runs with
  `-bytecode-compiler no`.
- **No proof delegation**, and `par:` runs sequentially.
- **Loops that never call `check_for_interrupt` can't be interrupted**,
  e.g. `do 100000000 idtac` (`Tacticals.tclDO`).
- **A JS stack overflow kills the worker** (a `RangeError`, not an OCaml
  `Stack_overflow`), e.g. on deep non-tail recursion in Ltac.
- **`.vo` files containing an integer that does not fit in 31 bits can't
  be loaded** (`input_value: integer too large`): in Corelib
  `Numbers.Cyclic.Int63.Sint63Axioms`, in Stdlib `Numbers.Cyclic.Int63.Uint63`
  and `Sint63` (primitive integers such as `min_int`). The one of `Uint63`
  is in an opaque proof, hence `--strip-opaques` makes it loadable. With the patches
  above, no other `.vo` file of Stdlib, mathcomp, mathcomp-analysis, Elpi,
  Hierarchy Builder, stdpp or Iris contains one.
- **Compiling the project** needs `_RocqProject` at the root of the first
  workspace folder; only `-Q`, `-R`, `-I`, `-arg` and the `.v` files are
  used. Project-local OCaml plugins can't be built.
- Plugins installed by `coq_makefile` have no `.cma`, only `.cmxs`.
- **Loading plugins is slow**: wasm_of_ocaml compiles their bytecode at
  each load. With `rocq c -time`, `From mathcomp Require Import boot order
  algebra` takes 14.5 s (2.5 s natively), of which 5.4 s load the Elpi
  plugin and its 20 findlib packages; reading the `.vo` files is about 3
  times slower than natively. The plugins could be precompiled when the
  root is made (by `vsrocq-make-web-root`), but this is not done:
  - `wasm_of_ocaml compile foo.cma -o foo.wasma` precompiles a library,
    which `Wasm_of_ocaml_compiler_dynlink.loadfile` loads without
    compiling it. Its code imports the units it uses by name, so the
    programs would have to be compiled in separate mode (`rocq c` then
    fails to build: `Could not find compilation unit for Dynlink,
    Findlib`), Rocq would need a hook to load the `.wasma` instead of the
    `.cma` (`Mltop`, which calls `Dynlink.loadfile`), and all the plugins
    would have to be precompiled (a `.cma` loaded with `Dynlink` can't
    refer to the units of a `.wasma`).
  - Alternatively, what `Dynlink` generates for a `.cma` only depends on
    the `.cma` and on the symbol table of the program: the root could ship
    the wasm generated by a first run of the program, loaded instead of
    compiling the bytecode, with a cache hook in `toplevel_compile` of
    `wasm_of_ocaml_compiler_dynlink`.

  Either way, the engine still compiles the wasm of the plugins; how much
  of the 5.4 s this is was not measured.

## Before anybody can use this

Status on 2026-12-15. Until all of this is done, a root can only be built
from the branches below, and the extension only exists as this branch.

### Upstream

- [x] **sel 0.10.0**: released and in opam
  ([ocaml/opam-repository#31347](https://github.com/ocaml/opam-repository/pull/31347)),
  no longer pinned.
- [ ] **wasm_of_ocaml**: a release with the four changes below. The latest
  is 6.5.0 (2026-10-22), without them.
  - [x] Tail-recursive `Tail_call.instructions`: merged,
    [ocsigen/js_of_ocaml#2642](https://github.com/ocsigen/js_of_ocaml/pull/2642).
  - [x] Command line from JavaScript: merged,
    [#2644](https://github.com/ocsigen/js_of_ocaml/pull/2644), **with another
    API**: `globalThis.scriptArgs`, not `globalThis.jsoo_argv`.
  - [x] Exit code to JavaScript: merged,
    [#2645](https://github.com/ocsigen/js_of_ocaml/pull/2645), **with another
    API**: `globalThis.quit`, not `globalThis.jsoo_exit`.
  - [ ] Pseudo filesystem: open,
    [#2658](https://github.com/ocsigen/js_of_ocaml/pull/2658), mergeable, no
    review yet. Rewritten on 2026-12-14 into 7 commits; the last one,
    "leave an in-memory directory without `process.chdir`", may make the
    `process.chdir` patch of `client/web/node-worker.js` unnecessary.
  - [x] Our branch `web-6.5` has the merged #2642, #2644 and #2645
    (2026-12-15); `web/worker.js` and `web/runner.js` use `scriptArgs` and
    `quit`.
  - [ ] `web-6.5` has the version of #2658 of 2026-11-27, not the one of
    2026-12-14.
- [ ] **zarith_stubs_js**: a release with the wasm support (v0.18), and
  that version in opam (which has v0.17.0). It is on `master` (2026-11-03).
  No PR: Jane Street releases it.
- [ ] **Rocq**: [rocq-prover/rocq#22875](https://github.com/rocq-prover/rocq/pull/22875),
  open, draft, "[poc]", 12 commits. Rebased on `master` on 2026-12-15 (it
  was 289 commits behind, no conflicts). CI failed before the rebase:
  Windows, `lint`, `doc:ml-api:odoc`.
  Then a Rocq release with it; until then roots are built from a
  development Rocq, with the libraries of the `core-dev` and `extra-dev`
  repositories.
- [ ] **Elpi**: [LPCIC/elpi#511](https://github.com/LPCIC/elpi/pull/511)
  merged on 2026-11-25, **not released** (latest 4.1.1, 2026-11-17). The
  branch `wasm-portable-depth` was deleted: the switch pins its commit
  `3ede43fd` (on 4.1.1) until a release.
- [ ] **micromega-plugin**:
  [rocq-community/micromega-plugin#12](https://github.com/rocq-community/micromega-plugin/pull/12),
  open, no review. 2 CI jobs fail (`rocq-elpi`, `hierarchy-builder`), in
  the Nix bundle `rocq-master`, which also fails on `master`. Then a release
  (latest v1.1.2). Only needed for mathcomp.

### VsRocq

- [ ] **The PR**: [rocq-prover/vsrocq#1407](https://github.com/rocq-prover/vsrocq/pull/1407)
  "wasm poc" is a draft, and **outdated**: it conflicts with `main` (61
  commits behind) in `client/src/utilities/toolchain.ts`,
  `language-server/dm/document.ml`, `dm/dune.in`, `tests/dune.in`,
  `vsrocqtop/dune.in`, `vsrocqtop/lspManager.ml`,
  `vsrocq-language-server.opam` and the callgraph whitelist. Rebase it, and
  split it into PRs that can be reviewed: the portable server, the web
  build, the browser entry, `vsrocq.useWasm`, the docs.
- [ ] **A release of the extension with the `browser` entry**, on the
  Marketplace and on Open VSX (a pre-release is enough). No PR. Without it
  vscode.dev can only load the extension with *Install Extension From
  Location*, from an HTTPS server, which is not for students.
- [ ] **Test on vscode.dev itself**: not done yet, only `@vscode/test-web`.
  Both a GitHub repository (`vscode.dev/github/<owner>/<repo>?vscode-coi`)
  and a local folder (*Open Folder*, File System Access API: Chromium
  browsers only).

### A root to use

- [ ] **`web-root.yml` has never run** (no repository has the workflow or
  Pages). It builds a root with only Corelib: for students, add Stdlib
  (the Rocq opam repositories, as in "Building the switch").
- [ ] **A public root at a stable URL**, e.g. on the Pages of a
  `rocq-prover` repository, for the `.vscode/settings.json` of the student
  projects. No PR. [docs/web-roots.md](docs/web-roots.md) proposes one per
  Rocq Platform release.

## Local checkouts

On the machine of the author (Enrico Tassi), where the work is done:

| Checkout | Branch | Remote with the branch | Notes |
|---|---|---|---|
| `~/VSCOQ/vsrocq.wa` | `web` | `origin` (rocq-prover/vsrocq) | worktree of `~/VSCOQ/main` |
| `~/VSCOQ/rocq.wa` | `web` | `origin` (gares/coq); `upstream` is rocq-prover/rocq | worktree of `~/COQ/master` |
| `~/VSCOQ/js_of_ocaml.wa` | `web-6.5` (and the PR branches on `master`) | `me` (gares/js_of_ocaml); `origin` is ocsigen | |
| `~/LPCIC/elpi.wasm` | `wasm-portable-depth` | merged in LPCIC/elpi | worktree of `~/LPCIC/elpi`; no longer pinned |
| `~/VSCOQ/micromega-plugin.wa` | `web` | same tree as `wasm-hash-mask` of rocq-community/micromega-plugin | no longer pinned |
| `~/VSCOQ/zarith-wasm` | `main` | none | obsolete, replaced by zarith_stubs_js |

The opam switch `vsrocq-wasm` pins `wasm_of_ocaml-compiler` and
`rocq-runtime`, `rocq-core`, `rocq-web` to these checkouts
(`git+file://`, so a commit is enough, no push), and the vsrocq packages
to `~/VSCOQ/vsrocq.wa` (rsync: the working tree). The other pins are the
GitHub URLs of "Building the switch". The demo root is `~/vsrocq-root`.
