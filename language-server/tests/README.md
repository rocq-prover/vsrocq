Survival guide
==============

To enable logging of, say, `document.diff`:
```shell
VSROCQ_ARGS=-vsrocq-d,document.diff dune test
```

To run only one test, edit `dune` and uncomment:
```lisp
  (inline_tests 
    ; (flags (-only-test d_tests.ml:28))
  )
```
the syntax is `<file_name>:<line_of_let%test..>`, i.e. line 28 of `d_test.ml` has:
```ocaml
let%test_unit "diff.3" = 
```

### `.vo` refresh integration test

With Rocq 9.3 and Dune 3.23 or later, run from `language-server` after building
`vsrocqtop` (ensure `rocq` and Dune are on `PATH`):

```sh
ROCQLIB="$(rocq c -where)" python3 -I tests/vo_refresh.py _build/install/default/bin/vsrocqtop
```

The test builds small Dune theories in temporary workspaces and drives the
server over stdio. It does not send a Reset request or restart the server.
