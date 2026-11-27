# 4. Usage scenarios

The same student project (see [3. The student project](3-student-project.md))
works in four ways. Only in the first one does the student install Rocq;
the other three use the web root (see
[2. Building and publishing a web root](2-web-root.md)).

| | The student installs | Not needed | Rocq and the language server | The files are | The `.vo` files go |
|---|---|---|---|---|---|
| A. Desktop VS Code, local Rocq (the standard setup) | VS Code, VsRocq, git, opam: Rocq, `vsrocq-language-server`, the libraries | | installed on the computer | a git clone, on the computer | next to the `.v` files |
| B. Desktop VS Code, web root | VS Code, VsRocq, git | opam, OCaml, Rocq, `vsrocq-language-server`, the libraries | from the web root | a git clone, on the computer | next to the `.v` files |
| C. vscode.dev, GitHub repository | VsRocq, in Chrome, Edge, Firefox or Safari (recent) | VS Code, git, opam, OCaml, Rocq, `vsrocq-language-server`, the libraries | from the web root | on GitHub, edited in the browser | into the uncommitted changes |
| D. vscode.dev, local folder | git (to get and commit the project), VsRocq in Chrome or Edge (not Firefox, not Safari) | VS Code, opam, OCaml, Rocq, `vsrocq-language-server`, the libraries | from the web root | a git clone, on the computer | next to the `.v` files |

In B, C and D the student installs **nothing of Rocq**: no opam, no OCaml,
no Rocq, no `vsrocq-language-server`, no library. All of them come,
compiled to WebAssembly, from the web root, which the teacher publishes
once for the whole course. In C and D the student does not even install VS
Code: vscode.dev runs in the browser, and the VsRocq extension is installed
there, in a click. In C, git is not needed either: vscode.dev commits to
GitHub. In D, git gets the project on the computer and commits the work
(vscode.dev can't run git on a local folder).

## Browsers

| | Chrome, Edge (and other Chromium browsers) | Firefox | Safari |
|---|---|---|---|
| C. vscode.dev, GitHub repository | yes, version 119 or later; **tested** | should work, version 122 or later; **not tested** | should work, version 18.2 or later (macOS, iOS, iPadOS); **not tested** |
| D. vscode.dev, local folder | yes; **tested** with `@vscode/test-web` only | **no** | **no** |

- **C** needs what wasm_of_ocaml needs (WebAssembly garbage collection and
  tail calls): Chrome 119, Firefox 122, Safari 18.2, or later. Interrupting
  Rocq also needs `SharedArrayBuffer`, which the three browsers provide
  when the page is cross-origin isolated (`?vscode-coi`). Only Chromium was
  tried, and only with `@vscode/test-web`, not on vscode.dev itself.
- **D** needs the File System Access API (*Open Folder* on a local
  folder), which only Chromium browsers implement. In Firefox and Safari
  vscode.dev can't open a local folder: use C (push the project to
  GitHub) or B instead.
- **A** and **B** don't involve a browser.

A, the standard setup, is the usual way of using VsRocq, and works with its current release. B,
C and D need the extension built from the branch `web`, until VsRocq is
released with this support (see
[README.wasm.md](../../README.wasm.md#trying-it-as-a-user)): a `.vsix` for
B, a folder served over HTTPS for C and D.

In B, C and D, Rocq runs in WebAssembly, and is slower than a native
installation: reading the `.vo` files takes about 3 times longer, loading a
plugin (e.g. Elpi, for mathcomp) several seconds. `vm_compute` and
`native_compute` are not available.

## A. Desktop VS Code, local Rocq (the standard setup)

For students who have, or can install, Rocq with opam (or the Rocq
Platform). The root is not used: Rocq, the language server and the
libraries are those of the student's opam switch, which must match the
course (same Rocq, same libraries).

1. Install Rocq, the language server and the libraries of the course in an
   opam switch: `opam install vsrocq-language-server rocq-stdlib`.
2. Install [VS Code](https://code.visualstudio.com/) and the VsRocq
   extension; if `vsrocqtop` is not in the `PATH` of VS Code, set
   `vsrocq.path` to it in the user settings.
3. Fork the course repository on GitHub, and clone the fork (see C). In
   its `.vscode/settings.json`, set
   `"vsrocq.useWasm": false` (a workspace setting wins over the user
   settings). Don't commit that change.
4. Compile the project in a terminal (the command **Rocq: Compile the
   project (WebAssembly)** needs `vsrocq.useWasm`):

   ```sh
   rocq makefile -f _RocqProject -o Makefile && make
   ```

   then open a `.v` file. Run `make` again after changing a file that
   others `Require`.

## B. Desktop VS Code, web root

## A. Desktop VS Code

For students who can install VS Code but not Rocq.

1. Install [VS Code](https://code.visualstudio.com/) and the VsRocq
   extension.
2. Fork the course repository on GitHub, and clone the fork (see C).
   Open its folder (*File → Open Folder*). Trust it
   when VS Code asks: the extension does not run in Restricted Mode.
3. Run **Rocq: Compile the project (WebAssembly)** (Ctrl+Shift+P), then
   open a `.v` file.

The first time, VsRocq downloads the language server from the root (about
20 MB) and keeps it in its storage; it is downloaded again only when the
root changes. The libraries are fetched from the root when a file
`Require`s them, at each start of the server. The "VsRocq" output channel
says which root is used.

The student commits and pushes to the fork with git, as usual; `.gitignore` keeps the
`.vo` files out.

## C. vscode.dev, GitHub repository

For students with only a browser: Chrome, Edge, Firefox or Safari, recent
(see [Browsers](#browsers)), and a GitHub account. The student works on
their own fork of the course repository, in the browser.

1. On GitHub, fork the course repository (*Fork*, on its page): the
   teacher's repository is read-only for students, so their work goes to
   their fork. A fork of a public repository is public.
2. In the browser, install the VsRocq extension in vscode.dev (once:
   Extensions view, search VsRocq).
3. Open `https://vscode.dev/github/<student>/<repo>?vscode-coi`: the
   fork, `<student>` being the GitHub account of the student. Sign in to
   GitHub when asked. Trust the repository.
4. Run **Rocq: Compile the project (WebAssembly)**, then open a `.v` file.

Keep `?vscode-coi` in the URL: without it Rocq can't be interrupted (a
long computation can only be stopped by reloading the page).

Nothing is written on the computer. vscode.dev reads the files of the fork
through the GitHub API; saving a file (Ctrl+S) keeps the change in the
storage of the browser, as an uncommitted change, and so do the `.vo`
files written by the compile command. Committing from the Source Control
view sends the commit directly to the fork on GitHub: there is no separate
push. Uncommitted changes are only in that browser: clearing its data, or a
private window, loses them. Commit often.

To get updates of the course repository, the student uses *Sync fork* on
the page of the fork, on GitHub.

Rocq, its libraries and the language server are fetched from the root.

## D. vscode.dev, local folder

For students with only a browser, and the project on their computer: a git
clone of their fork (see C), or a downloaded zip of the repository. Needs Chrome or Edge (or
another Chromium browser): Firefox and Safari can't open local folders (see
[Browsers](#browsers)).

1. Install the VsRocq extension in vscode.dev, as in C.
2. Open <https://vscode.dev/?vscode-coi>, then *Open Folder*, and choose
   the project folder. Allow the browser to edit the files. Trust the
   folder.
3. Run **Rocq: Compile the project (WebAssembly)**, then open a `.v` file.

The files are saved on the computer, as in A and B; the `.vo` files are written
next to the `.v` files. vscode.dev can't run git on a local folder: the
student commits with another git client, or not at all.

## What to try in a demo

With the two-file project of [3. The student project](3-student-project.md):

1. Open `theories/Exercises.v` before compiling: `From Course Require
   Import Defs` fails (no `Defs.vo`).
2. Run **Rocq: Compile the project (WebAssembly)**: the "Rocq Compile"
   panel shows `rocq dep`, then `rocq c` on `Defs.v`. The error goes away.
3. Change a lemma of `Defs.v`, compile again: `Exercises.v` is checked
   against the new version.
4. Start a long computation, then edit the file above it: the computation
   is interrupted.
