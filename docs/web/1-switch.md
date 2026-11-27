# 1. The opam switch

A web root is made from an opam switch in which Rocq and the language
server were compiled to WebAssembly. This page explains how to create that
switch. It is only needed while the changes listed in
[README.wasm.md](../../README.wasm.md#before-anybody-can-use-this) are not
released: then the switch will be an ordinary one, with released packages.

Next: [2. Building and publishing a web root](2-web-root.md).

## Requirements

- opam ≥ 2.1;
- [binaryen](https://github.com/WebAssembly/binaryen) ≥ 119 (`wasm-opt` in
  the `PATH`), used by wasm_of_ocaml;
- node ≥ 22, to run the tests;
- about 8 GB of memory per parallel job. Use `OPAMJOBS=4` (or less): with
  one job per core, compiling Rocq may exhaust the memory.

## Creating the switch

The switch is called `vsrocq-wasm`. `--no-switch` keeps your current
switch; `--set-switch` uses the new one in this shell only.

```sh
opam switch create vsrocq-wasm 5.4.1 --no-switch
eval $(opam env --switch=vsrocq-wasm --set-switch)
export OPAMJOBS=4
```

Pin the patched packages. Each pin says what it is waiting for:

```sh
# wasm_of_ocaml: the tail-call fix, the command line and the exit code from
# JavaScript, the pseudo filesystem (not released yet)
opam pin add -n wasm_of_ocaml-compiler.6.5.0 "git+https://github.com/gares/js_of_ocaml.git#web-6.5"
# the Zarith primitives for wasm (not released yet)
opam pin add -n zarith_stubs_js "git+https://github.com/janestreet/zarith_stubs_js.git#master"
# Rocq, with 31-bit integers and the rocq-web package (rocq-prover/rocq#22875)
for p in rocq-runtime rocq-core rocq-web; do
  opam pin add -n $p "git+https://github.com/gares/coq.git#web"
done
# the language server, from a checkout of the branch web of vsrocq
opam pin add -n vsrocq-language-server ./language-server
opam pin add -n vsrocq-language-server-web ./web
opam install vsrocq-language-server-web rocq-web
```

The two packages that make a web root:

- `vsrocq-language-server-web`: the VsRocq language server compiled to
  WebAssembly, the JavaScript that runs it, and `vsrocq-make-web-root`;
- `rocq-web` (from Rocq): `rocq c` and `rocq dep` compiled to WebAssembly,
  used by **Rocq: Compile the project (WebAssembly)**. The first package
  depends on it, so it would be installed anyway.

With them comes Rocq with its Corelib only.

## Adding libraries

The Rocq of the switch is a development version, so the libraries come
from the development repositories of Rocq:

```sh
opam repo add rocq-released https://rocq-prover.org/opam/released --this-switch
opam repo add rocq-core-dev https://rocq-prover.org/opam/core-dev --this-switch
opam repo add rocq-extra-dev https://rocq-prover.org/opam/extra-dev --this-switch
opam install rocq-stdlib
```

Libraries using Elpi (Hierarchy Builder, hence mathcomp) and mathcomp's
use of micromega need two more pins, Iris two others:

```sh
# Elpi: indexing depth that fits in 31 bits (LPCIC/elpi#511, merged, not
# released; this commit is on 4.1.1)
opam pin add -n elpi.4.1.1 "git+https://github.com/LPCIC/elpi.git#3ede43fd2a05e997a4e5cb04861d63e69d75854e"
# micromega: hash masks that fit in 31 bits (rocq-community/micromega-plugin#12)
opam pin add -n rocq-micromega-plugin.dev "git+https://github.com/rocq-community/micromega-plugin.git#wasm-hash-mask"
# stdpp 1.13.0 and Iris 4.5.0 do not build with this Rocq: use their master
opam pin add -n rocq-stdpp.dev "git+https://gitlab.mpi-sws.org/iris/stdpp.git#master"
opam pin add -n rocq-iris.dev "git+https://gitlab.mpi-sws.org/iris/iris.git#master"
opam install rocq-mathcomp-analysis rocq-iris
```

## Checking the switch

`web/test/rocq-c/run.sh` compiles small files using Elpi, Hierarchy
Builder, mathcomp, mathcomp-analysis and Iris with the wasm `rocq c`, under
node, and checks the result. A file is skipped when its library is not
installed.

```sh
web/test/rocq-c/run.sh
```

## Updating the switch

After a change to the language server (in this checkout):

```sh
opam reinstall vsrocq-language-server vsrocq-language-server-web
```

After a change to a git pin, `opam update <package>` before
`opam reinstall <package>` (opam does not fetch the branch again by
itself). Changing Rocq recompiles every library of the switch.
