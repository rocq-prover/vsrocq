# 3. The student project

A student project is a git repository with the `.v` files, a
`_RocqProject`, and a `.vscode/settings.json` that points VsRocq to a web
root. The same repository works in desktop VS Code and in VS Code for the
web; see [4. Usage scenarios](4-usage.md).

Previous: [2. Building and publishing a web root](2-web-root.md).

## Layout

An example with two files, where the second uses the first:

```
.vscode/settings.json
.gitignore
_RocqProject
theories/Defs.v
theories/Exercises.v
```

`_RocqProject`:

```
-Q theories Course
theories/Defs.v
theories/Exercises.v
```

`theories/Exercises.v` starts with:

```coq
From Course Require Import Defs.
```

`.gitignore`, so that the compiled files are not committed:

```
*.vo
*.vok
*.vos
*.glob
.*.aux
```

## `.vscode/settings.json`

```json
{
  "vsrocq.web.root": "https://<owner>.github.io/<repo>/rocq-dev/",
  "vsrocq.useWasm": true,
  "vsrocq.proof.mode": 1
}
```

- `vsrocq.web.root`: the URL of the root (see
  [2. Building and publishing a web root](2-web-root.md)), with the final
  `/`. In VS Code for the web it is the only way to get Rocq.
- `vsrocq.useWasm`: in desktop VS Code, use the root too, instead of a
  Rocq installed on the computer. Without it the desktop extension ignores
  `vsrocq.web.root` and needs `vsrocqtop` (from opam). A workspace
  setting wins over the user settings: a student who uses their own Rocq
  installation sets it to `false` in their copy (scenario A of
  [4. Usage scenarios](4-usage.md)).
- `vsrocq.proof.mode`: `1` checks the document continuously, as the
  student types. The default, `0`, checks it only when stepping (Alt+↓);
  until then, only the errors found while reading the file (such as a
  missing library) are shown.

## Requiring the other files of the project

`Require` reads the compiled `.vo` files. Before working on
`Exercises.v`, the student runs **Rocq: Compile the project (WebAssembly)**
(from the command palette, Ctrl+Shift+P): it reads `_RocqProject`, and
compiles the files whose `.vo` is missing or older than the `.v`, in
dependency order. The output is in the "Rocq Compile" panel. The open
documents are then checked again.

The command must be run again after changing `Defs.v`.

Only the options `-Q`, `-R`, `-I` and `-arg` of `_RocqProject` are used,
and `_RocqProject` must be at the root of the folder. Projects with OCaml
plugins of their own can't be compiled.

## Checking the project

The root must provide every library the files `Require`, compiled with the
same Rocq. Check the project before giving it to students, in one of the
ways of [4. Usage scenarios](4-usage.md).
