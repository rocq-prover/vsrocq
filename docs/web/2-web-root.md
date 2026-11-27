# 2. Building and publishing a web root

A *web root* is a trimmed copy of an opam switch, published as static
files: the VsRocq language server (`vsrocqtop`, from the package
`vsrocq-language-server-web`, with the JavaScript that runs it), `rocq c`
and `rocq dep`, all compiled to WebAssembly; the `.vo` files and the
plugins of the libraries installed in the switch; and a `manifest.json`
listing them. The VsRocq extension is not in the root: it is installed in
VS Code (or vscode.dev) as usual, and fetches from the root the files it
needs, when it needs them. All the users of a course can share the same
root.

Previous: [1. The opam switch](1-switch.md). Next:
[3. The student project](3-student-project.md).

## Building the root

In the switch (see [1. The opam switch](1-switch.md)):

```sh
vsrocq-make-web-root --compress ~/vsrocq-root
```

- `--compress` publishes the `.vo`, `.cma` and `.cmo` files compressed with
  gzip; VsRocq decompresses them when it fetches them. Always use it: it
  halves the size.
- `--strip-opaques` removes the bodies of the proofs ended by `Qed` from the
  `.vo` files: smaller, but `Print` of such a lemma fails. Not useful for a
  course root.
- `--dry-run` prints the sizes without writing anything.
- `--prefix` selects another switch than the current one.

The command lists the `.vo` files that cannot be loaded in WebAssembly
(they contain an integer that does not fit in 31 bits; in Corelib and
Stdlib, the ones about primitive integers). They are published anyway;
`Require` of them fails with `input_value: integer too large`.

If the directory is already a root, the command updates it: only the files
that changed are written, and the files no longer in the switch are
removed. When nothing changed it takes about a second; a full root takes
a minute.

Sizes, with `--compress`: Corelib only, about 50 MB (of which 47 MB are
the programs and Rocq's plugins); with Stdlib, about 75 MB; with
mathcomp-analysis and Iris too, 232 MB. A user only downloads what their files
`Require`.

## Trying the root locally

The root must be served over HTTP with the header
`Access-Control-Allow-Origin: *`. `web/test/serve.py` does it, on port
8001 (port 8000 serves a test page):

```sh
python3 web/test/serve.py web/test ~/vsrocq-root
```

The root is then `http://127.0.0.1:8001/`. The test page,
<http://127.0.0.1:8000/index.html>, checks a small file with the root and
prints `OK` in the terminal of `serve.py`, which then stops.

## Publishing the root on GitHub Pages

Any static web server with the CORS header above works. GitHub Pages sends
it, and is free for public repositories.

### By hand

Push the root to the branch `gh-pages` of a repository, in a directory, for
example `rocq-dev`, and enable Pages on that branch (*Settings → Pages →
Source: Deploy from a branch*). The root is then
`https://<owner>.github.io/<repo>/rocq-dev/`.

GitHub Pages refuses files over 100 MB and sites over 1 GB: with
`--compress`, the largest file of a root is a few MB.

### With GitHub Actions

`.github/workflows/web-root.yml`, in the branch `web` of VsRocq, does it
all: it creates the switch, makes the root with `--compress`, and publishes
it at `https://<owner>.github.io/<repo>/rocq-dev/`.

1. Push the branch to a repository of yours.
2. *Settings → Pages → Source*: *GitHub Actions*.
3. *Actions → Publish the web opam root → Run workflow*.

The workflow installs Corelib only. For a course, add the libraries the
students need to the step *Install*, after adding the opam repositories of
Rocq, as in [1. The opam switch](1-switch.md#adding-libraries):

```yaml
      - name: Install
        run: |
          opam repo add rocq-released https://rocq-prover.org/opam/released
          opam repo add rocq-core-dev https://rocq-prover.org/opam/core-dev
          opam repo add rocq-extra-dev https://rocq-prover.org/opam/extra-dev
          opam install -y vsrocq-language-server-web rocq-web rocq-stdlib
```

The workflow has not run on GitHub yet.

## Changing a published root

A root is used by students while they work: change it between sessions.
Adding a library is safe. Changing the version of Rocq or of a library
invalidates the `.vo` files the students compiled: they have to compile
their project again.
