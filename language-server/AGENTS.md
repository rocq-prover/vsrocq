# AGENTS.md — VSRocq language server

This directory is the OCaml language server for Rocq (`vsrocq-language-server`).
It is client-agnostic: it speaks LSP plus a small set of `prover/*` extensions
over stdin/stdout. The VS Code client lives in `../client` and is out of scope
unless explicitly asked.

## Orientation

- `README.md` here is stale on one point: `sel/` is an external opam
  dependency (`sel >= 0.8.0`), not a directory in this repo.
- `../docs/ARCHITECTURE.md` has the component map; `../docs/protocol.md` is the
  wire-protocol reference (standard LSP support table, `prover/*` messages,
  settings schema). Keep `../docs/protocol.md` in sync when changing the wire
  protocol.
- `../docs/developers.md` covers build, release, and local-Rocq builds.

Top-level components:

| Dir | Library | Role |
|---|---|---|
| `vsrocqtop/` | executable `vsrocqtop` | entry point, event loop, LSP dispatch, per-document state table, CLI args |
| `protocol/` | `vsrocq-language-server.lsp` | `prover/*` message types, settings schema, proof state JSON, `LspWrapper` (position/range helpers), `Printing`/`PpString` encoding |
| `dm/` | `vsrocq-language-server.dm` | document manager: parsing, scheduling, checking, execution, queries, completion, folding, delegation, logging |
| `language/` | `vsrocq-language-server.language` | hover text rendering from Rocq env/evar_map |
| `tests/` | `tests` (inline tests) | unit tests for `dm`, `protocol`, `language` |
| `benches/` | `benches` | Bechamel micro-benchmarks |

## Git is read-only

**Never stage files (`git add`) and never commit (`git commit`), and do not
otherwise mutate the git state (no `git reset`, `git restore`, `git checkout`,
`git stash`, branch switching, etc.). Treat git strictly as read-only: use
`git status`, `git diff`, `git log`, `git show`, `git blame` for inspection
only. Leave staging and committing to the user.

## Build and test

`dune` files (outside root) are **generated** from `dune.in` by the Makefile
because they depend on the installed Rocq version. They are gitignored, and
`dune` in the generated files is read-only. Never edit them; edit `dune.in`
and regenerate.

```sh
opam exec -- make dev          # generate dune files + dune build --profile dev
opam exec -- make test         # dune runtest (sets ROCQLIB/COQLIB from rocq/coqc)
opam exec -- make fatalwarnings
opam exec -- make dune-files   # only regenerate dune / vsrocq_config.mlh
```

If `dune build` fails with `cannot open imported file: vsrocqtop/vsrocq_config.mlh`
or complains about missing libs, you skipped `make dune-files` or are outside
the project opam switch (`opam exec --` or `eval $(opam env)`).

Use `opam exec --` (or an activated switch); a bare `dune` may pick a different
switch than the one with `sel`, `lsp`, `memprof-limits`, etc.

Logging while testing/running: select components with `VSROCQ_ARGS` or the
`-vsrocq-d` flag, e.g. `VSROCQ_ARGS=-vsrocq-d,document.diff make test` or
`-vsrocq-d all`. Before `initialize` completes, debug lines are written to
`/tmp/vsrocq_init_log.*` instead of the protocol stream.
Test helper: `tests/README.md` explains running a single inline test via
`(flags (-only-test file.ml:line))` in `tests/dune` (generated — temporarily).
`tests/common.ml` has `em_init_test_doc`, `handle_dm_events`, and the
`P`/`E`/`O` sentence-spec helpers.

Rocq version compatibility: 8.18–9.3 (9.2 in this checkout). Use `[%%if rocq = ...]`
conditional compilation and `[%%import "vsrocq_config.mlh"]` (for LSP library
version checks); never assume a single version. `ppx_optcomp` cookie is set by
the generated dune files.

Formatting config is `.ocamlformat` (`m = 80`); match surrounding style,
2-space indent, `.mli` files for `dm` modules.

## Architecture / event loop

The server is single-threaded with a priority queue from `Sel`:

- `vsrocqtop/vsrocqtop.ml`: initializes Rocq (`Coqinit.init_*`), freezes the
  initial `Vernacstate`, then loops: `Sel.pop` ready events →
  `LspManager.handle_event` → enqueue returned events.
- `vsrocqtop/lspManager.ml` is the heart:
  - stdin reader `Sel.On.httpcle` turns JSON-RPC packets into
    `LspManagerEvent (Receive ...)`.
  - `states : (path, { st : DocumentManager.state; visible : bool }) Hashtbl.t`
    holds one document state per open file, keyed by `DocumentUri.to_path`.
  - Handlers **return event lists**; they do not block. Side output is
    `output_json` / `output_notification` to stdout.
  - `handle_lsp_event` decodes packets; requests go through `Request.Client.t_of_jsonrpc`
    (standard LSP or `prover/*`), notifications through
    `Notification.Client.of_jsonrpc`; responses are built with
    `Request.Client.yojson_of_result` and `Jsonrpc.Response.ok/error`.
  - Document operations mutate the state returned by `Dm.DocumentManager.*`,
    store it back with `replace_state`, and inject DM events with
    `inject_dm_events`.
  - `handle_event` for `DocumentManagerEvent` calls
    `Dm.DocumentManager.handle_event`, stores updated state, calls
    `update_view` (highlights + diagnostics, gated on diagnostics enabled),
    and forwards notifications.
- `dm/documentManager.ml` orchestrates: parsing/validation (`Document`),
  scheduling (`Scheduler`), checking (`CheckingManager`), execution
  (`ExecutionManager`), queries (`QueryManager`), completion, folding,
  search (`SearchQuery`).
- `dm/proverThread.ml` runs Rocq-state-touching work on one sequentialized
  prover thread (`ProverThread.run/try_run/eventually_run`); it can be
  interrupted and preempted. Delegated proofs use worker processes via
  `DelegationManager` (`vsrocqtop_proof_worker`, `vsrocqtop_tactic_worker`).
- Priorities are in `dm/priorityManager.ml` (higher = later; lsp_message,
  parsing, execution, proof_view etc.).

## Adding or changing an LSP message

All wire types and dispatch are explicit; there is no reflection.

1. **Protocol types**: add payload record(s) and variant constructor in
   `protocol/extProtocol.ml`:
   - client→server request: `Request.Client`, decode in `t_of_jsonrpc` under
     its method string (e.g. `"prover/foo"`) and encode result in
     `yojson_of_result`;
   - client→server notification: `Notification.Client`, decode in `of_jsonrpc`;
   - server→client notification: `Notification.Server`, encode in `to_jsonrpc`
     (method string + params as `Jsonrpc.Structured`).
   Standard LSP messages (`Std` constructors) are delegated to the `lsp` library.
2. **Capabilities**: advertise any standard capability in `do_initialize` in
   `vsrocqtop/lspManager.ml`.
3. **Handler**: implement in `vsrocqtop/lspManager.ml` (request handlers return
   `(result, error) result * events`, notification handlers return `events`),
   add the case to `dispatch_request` / `dispatch_notification` and for
   standard requests `dispatch_std_request`.
4. **Document manager API**: add the operation to `dm/documentManager.mli` and
   implement it in `dm/documentManager.ml` (usually calling `QueryManager`,
   `Document`, or `CheckingManager`), plus any new `ProverThread.run` wrapper
   for Rocq API work.
5. Update `../docs/protocol.md`.

Important wire/dispatch invariants:

- **Every request must get a response.** `dispatch_decoded_and_respond` wraps
  handlers, catches JSON decode errors (`InvalidParams`) and noncritical
  exceptions (`InternalError`), and responds. Unknown requests get a
  `RequestFailed` error; unknown notifications are ignored.
- Requests on an unknown document return `{code=None; message="Document does not exist"}`
  (via `with_document_request` / `with_document` helpers).
- Requests whose handler needs the parsed document may be deferred while
  `DocumentManager.is_parsing`; currently only `DocumentSymbol` and
  `TextDocumentFoldingRange` are listed in `deferred_request_target`. Deferred
  requests are resumed in `resume_deferred_requests`; `$/cancelRequest` is
  handled by `cancel_deferred_request` (respond `RequestCancelled`).
  If you add a deferred request also update cancellation/release handling.
- `textDocument/didChange` is incremental only: every change must carry a
  `range`; whole-document changes raise `Invalid_argument` (see `mk_text_edit`
  and the `lsp < (1,28,0)` compat shim). `didOpen` on an already-open path
  applies a full-range replacement edit if text differs.
- `didClose` marks the tab invisible and cancels deferred requests; invisible
  documents can be purged when memory exceeds `memory.limit` GB.
- `output_json` writes LSP framing manually (`Content-Length: N\r\n\r\n`);
  never print to stdout outside it. Logs go to stderr.
- `lsp` library version compat is needed (see `lsp < (1,28,0)` conditionals in
  `lspManager.ml` for content-change types, `SelectionRange` result, server
  info, and `Initialized` params). Keep both branches compiling.

## Settings

`protocol/settings.ml` defines the JSON settings schema decoded from
`initializationOptions` and `workspace/didChangeConfiguration.settings`.
Follow the compatibility rules in its header:

- every record field needs `[@default ...]` (decoding `{}` must work);
- every record needs `[@@yojson.allow_extra_fields]`;
- never rename or change a field's type; add fields instead.

Client-only fields are listed in `client_only_fields` and filtered from the
unknown-settings warning. `warn_on_unknown_settings` sends a `window/showMessage`
warning once per changed set of unknown fields. `do_configuration` propagates
settings into `ExecutionManager.set_options`,
`CheckingManager.set_options`, and refs (`full_diagnostics`, `full_messages`,
`max_memory_usage`). `workspace/configuration` is sent after `initialize` with
`conf_request_id = max_int`, but the client's reply is deliberately ignored.

## Testing and debugging tips

- Unit tests are OCaml inline tests (`let%test_unit "name" = ...`) using
  `ppx_inline_test`/`ppx_assert`; `tests/common.ml` builds real Rocq states.
- When touching parser/document logic, tests in `d_tests.ml`, `dm_tests.ml`,
  `em_tests.ml`, `folding_tests.ml`, `selection_range_tests.ml`,
  `query_manager_tests.ml`, `settings_tests.ml` are the relevant ones.
- To exercise the server end-to-end without an editor, run
  `_build/install/default/bin/vsrocqtop` (after `dune build`) and speak LSP
  framing over stdin/stdout; pass `-vsrocq-d all` for verbose logs and look
  at `stderr` and `/tmp/vsrocq_init_log.*`.
- `prover/documentState` returns a textual dump of a document's internal state
  and is useful for debugging from a client.
- Do not break the build in `fatalwarnings` profile (`-warn-error +A`, with
  `-w -9`); `dev` profile disables warnings-as-errors.
- Avoid client-specific (VS Code) assumptions in this directory; behavior
  should be driven by standard LSP plus `prover/*` messages and settings.
