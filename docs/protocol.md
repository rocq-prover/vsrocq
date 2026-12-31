# Rocq Language Server Protocol

VsRocq follows version 3.17 of the [language server protocol](https://microsoft.github.io/language-server-protocol/specifications/lsp/3.17/specification/).
We implement a few custom requests and notifications, which we detail here.

- [Standard Protocol Support](#standard-protocol-support)
- [Initialization](#initialization)
- [Common types](#common-types)
- [Rocq LSP Requests](#rocq-lsp-requests)
  - [`prover/search`](#proversearch)
  - [`prover/check`](#provercheck)
  - [`prover/about`](#proverabout)
  - [`prover/locate`](#proverlocate)
  - [`prover/print`](#proverprint)
  - [`prover/resetRocq`](#proverresetrocq)
  - [`prover/documentProofs`](#proverdocumentproofs)
  - [`prover/documentState`](#proverdocumentstate)
  - [`prover/printingOptions`](#proverprintingoptions)
  - [`prover/setPrintingOption`](#proversetprintingoption)
  - [`prover/resetPrintingOptions`](#proverresetprintingoptions)
  - [`prover/interpretToPoint`](#proverinterprettopoint)
  - [`prover/stepForward`](#proverstepforward)
  - [`prover/stepBackward`](#proverstepbackward)
  - [`prover/interpretToEnd`](#proverinterprettoend)
  - [`prover/interrupt`](#proverinterrupt)
- [Rocq LSP Notifications](#rocq-lsp-notifications)
  - [Client to server](#client-to-server)
  - [Server to client](#server-to-client)
    - [`prover/updateHighlights`](#proverupdatehighlights)
    - [`prover/proofView`](#proverproofview)
    - [`prover/moveCursor`](#provermovecursor)
    - [`prover/searchResult`](#proversearchresult)
    - [`prover/blockOnError`](#proverblockonerror)
    - [`prover/debugMessage`](#proverdebugmessage)
- [Configuration](#configuration)
- [External Extension API](#external-extension-api)

## Standard Protocol Support

The server answers any request not listed here with a `RequestFailed` error and ignores any notification not listed here.

| Feature | Status | Notes |
|---|---|---|
| `initialize`, `initialized`, `shutdown`, `exit` | ✅ | See [Initialization](#initialization). |
| `textDocument/didOpen`, `didChange`, `didClose` | ✅ | Incremental sync. Every change must include a range; full-text changes are not supported. |
| `textDocument/completion` | ✅ | Builtins are always suggested; lemma completions are experimental, see [Configuration](#configuration). |
| `textDocument/hover` | ✅ | |
| `textDocument/definition` | ✅ | Rocq 9.0 and later only. Not advertised on Rocq 8.18 to 8.20. |
| `textDocument/documentHighlight` | ✅ | |
| `textDocument/documentSymbol` | ✅ | |
| `textDocument/foldingRange` | ✅ | |
| `textDocument/selectionRange` | ✅ | |
| `textDocument/publishDiagnostics` | ✅ | See [Settings for diagnostics](#settings-for-diagnostics). |
| `workspace/didChangeConfiguration` | ✅ | See [Configuration](#configuration). |
| `workspace/configuration` | ⚠️ | Sent after `initialize`, but the server discards the client's reply. Settings only take effect through `initializationOptions` and `workspace/didChangeConfiguration`. |
| `window/showMessage` | ✅ | Errors, for instance when opening a document fails, and warnings about unknown settings, see [Configuration](#configuration). |
| `$/cancelRequest`, `$/setTrace`, `$/logTrace`, `$/progress` | ❌ | |
| `completionItem/resolve` | ❌ | |
| `textDocument/willSave`, `willSaveWaitUntil`, `didSave` | ❌ | |
| Notebook document synchronization | ❌ | |
| `textDocument/declaration`, `typeDefinition`, `implementation`, `references` | ❌ | |
| Call hierarchy, type hierarchy | ❌ | |
| `textDocument/codeAction` | ❌ | |
| `textDocument/rename`, `prepareRename`, `linkedEditingRange` | ❌ | |
| `textDocument/formatting`, `rangeFormatting`, `onTypeFormatting` | ❌ | |
| `textDocument/signatureHelp` | ❌ | |
| `textDocument/codeLens`, `documentLink`, `documentColor` | ❌ | |
| `textDocument/semanticTokens` | ❌ | The custom [`prover/updateHighlights`](#proverupdatehighlights) notification covers checking progress. |
| `textDocument/inlayHint`, `inlineValue`, `moniker` | ❌ | |
| `textDocument/diagnostic`, `workspace/diagnostic` | ❌ | Diagnostics are push only. |
| `workspace/symbol`, `executeCommand`, `applyEdit` | ❌ | |
| `workspace/workspaceFolders`, `didChangeWorkspaceFolders`, `didChangeWatchedFiles` | ❌ | |
| File operations (`workspace/willCreateFiles` and similar) | ❌ | |
| `window/showMessageRequest`, `showDocument`, `workDoneProgress/create` | ❌ | |
| `window/logMessage` | ❌ | The server sends debug output through the custom `prover/debugMessage` notification. |


## Initialization

In its response to `initialize`, the server reports its own version in
`serverInfo`, and the Rocq and OCaml versions it was built against in
`capabilities.experimental`.
The `initializationOptions` of the request carry the server settings, see [Configuration](#configuration).

```typescript
interface ServerInfo {
    name: "vsrocq-language-server";
    // vsrocq version, e.g. "2.5.1"
    version: string;
}

interface RocqInfo {
    // Rocq version the server was compiled against, e.g. "9.2"
    version: string;
    // OCaml version used to compile Rocq, e.g. "4.14.2"
    ocamlVersion: string;
}

// @since 2.6.0
interface ExperimentalCapabilities {
    rocq: RocqInfo;
}
```

## Common types

Several requests and notifications return Rocq output as a `PpString`.
It is a nested array that keeps Rocq's layout boxes and syntax tags, so a client can display it with syntactic coloration.

```typescript
type PpTag = string;

type BlockType =
  | ["Pp_hbox"]
  | ["Pp_vbox", integer]
  | ["Pp_hvbox", integer]
  | ["Pp_hovbox", integer];

type PpString =
  | ["Ppcmd_empty"]
  | ["Ppcmd_string", string]
  | ["Ppcmd_glue", PpString[]]
  | ["Ppcmd_box", BlockType, PpString]
  | ["Ppcmd_tag", PpTag, PpString]
  | ["Ppcmd_print_break", integer, integer]
  | ["Ppcmd_force_newline"]
  | ["Ppcmd_comment", string[]];
```

## Rocq LSP Requests

The current list of supported requests is the following:
- `prover/search`: Runs Rocq `Search` on a given input
- `prover/check`: Runs Rocq `Check` on a given input
- `prover/about`: Runs Rocq `About` on a given input
- `prover/locate`: Runs Rocq `Locate` on a given input
- `prover/print`: Runs Rocq `Print` on a given input
- `prover/resetRocq`: Resets a document to its initial Rocq state
- `prover/documentProofs`: Lists the proofs of a document and their proof scripts
- `prover/documentState`: Returns the server's internal state of a document, for debugging
- `prover/printingOptions`: Lists the Rocq printing flags and their values
- `prover/setPrintingOption`: Overrides a Rocq printing flag for a document
- `prover/resetPrintingOptions`: Removes the printing flag overrides of a document
- `prover/interpretToPoint`: Checks the document up to a given position
- `prover/stepForward`: Checks one more sentence, after the last checked one
- `prover/stepBackward`: Moves back one sentence, before the last checked one
- `prover/interpretToEnd`: Checks the whole document
- `prover/interrupt`: Stops the checking in progress for a document

The server answers a request whose parameters are malformed with an `InvalidParams` error.

### `prover/search`
Runs Rocq `Search` on a given input. The (current) response is always `null`.

``` typescript
// @since 2.3.0
interface SearchRocqRequest {
    // For instance a UUID. Results use it to reference the matching request.
    id: string;
    textDocument: VersionedTextDocumentIdentifier;
    // The pattern to use for the Rocq search command
    pattern: string;
    // Position used to decide the Rocq state where the search should run.
    // The server uses the state of the sentence that ends right before this position.
    // If that sentence has not been checked, it uses the initial state.
    position: Position;
}
```

Listen to the [`prover/searchResult`](#proversearchresult) notification for the results. The server sends one notification per result, each with the `id` of the request.

### `prover/check`
Synchronous request.

```typescript
// @since 2.3.0
interface CheckRocqRequest {
    textDocument: VersionedTextDocumentIdentifier;
    pattern: string;
    position: Position;
};

type CheckRocqResponse = PpString;
```

### `prover/about`
Synchronous request.
```typescript
// @since 2.3.0
interface AboutRocqRequest {
    textDocument: VersionedTextDocumentIdentifier;
    pattern: string;
    position: Position;
}

type AboutRocqResponse = PpString;
```

### `prover/locate`
Synchronous request.
```typescript
// @since 2.3.0
interface LocateRocqRequest {
    textDocument: VersionedTextDocumentIdentifier;
    pattern: string;
    position: Position;
};

type LocateRocqResponse = PpString;
```

### `prover/print`
Synchronous request.
Runs the command `Print <pattern>.` in the state of the sentence before `position` and returns what it prints.
`pattern` is anything that can follow `Print`: a name (`foo`, `foo@{u}`, `foo, bar`) or another form of `Print` (`Options`, `Assumptions foo`, `Table Printing Coercions`, `Ltac my_tac`, ...).

```typescript
// @since 2.3.0
interface PrintRocqRequest {
    textDocument: VersionedTextDocumentIdentifier;
    // The argument of Print, for instance "foo" or "Assumptions foo".
    // Before 2.6.0, only a name.
    pattern: string;
    position: Position;
};

type PrintRocqResponse = PpString;
```

### `prover/resetRocq`
Resets the document to its initial Rocq state and discards the checking results.
The server parses the document again, and its `Require` commands load the dependencies again when checking reaches them.
Printing flag overrides are kept.
The response is `null`.
Listen to [`prover/updateHighlights`](#proverupdatehighlights) and `textDocument/publishDiagnostics` for the new state.

```typescript
// @since 2.3.0
interface ResetRocqRequest {
    textDocument: TextDocumentIdentifier;
}
```

### `prover/documentProofs`
Lists the proofs of the document, with the statement and the proof script of each one.
If the document is still being parsed, the server answers with a `ServerCancelled` error (`-32802`).

```typescript
// @since 2.3.0
interface DocumentProofsRequest {
    textDocument: TextDocumentIdentifier;
}

type ProofStatement = {
    range: Range;
    statement: string;
};

type ProofStep = {
    range: Range;
    tactic: string;
    // error attached to this step, if any; diagnostics are canonical
    // @since 2.6.0
    checkingError: Nullable<PpString>;
};

interface ProofBlock {
    statement: ProofStatement;
    range: Range;
    steps: ProofStep[];
    // how the proof is terminated, for instance:
    //  Qed. -> 'Opaque'
    //  Abort. -> 'Drop'
    //  no terminator -> null
    // @since 2.6.0
    qedType: Nullable<'Axiom' | 'Defined' | 'Opaque' | 'Drop'>;
    // true when the whole block has been processed (not a "proved" flag)
    // @since 2.6.0
    fullyChecked: boolean;
}

interface DocumentProofsResponse {
    proofs: ProofBlock[];
}
```

### `prover/documentState`
Returns the server's internal state of the document as text, for debugging.
The format of the text is not specified.

```typescript
// @since 2.3.0
interface DocumentStateRequest {
    textDocument: TextDocumentIdentifier;
}

interface DocumentStateResponse {
    document: string;
}
```

### `prover/printingOptions`
Lists the Rocq printing flags (`Printing ...` options with a boolean value) and their values in the Rocq state at a position.

```typescript
// @since 2.6.0
interface PrintingOptionsRequest {
    textDocument: VersionedTextDocumentIdentifier;
    position: Position;
}

interface PrintingOption {
    // For instance "Printing All"
    name: string;
    value: boolean;
    // true when prover/setPrintingOption set this flag for the document
    overridden: boolean;
}

interface PrintingOptionsResponse {
    options: PrintingOption[];
}
```

### `prover/setPrintingOption`
Overrides a Rocq printing flag for the whole document.
The override applies to what the server prints: goals, query results and hovers.
It does not change how the document is checked.
The response is `null`, or a `RequestFailed` error for a name that is not a printing flag.
Listen to [`prover/proofView`](#proverproofview) for the goals printed with the new value.

```typescript
// @since 2.6.0
interface SetPrintingOptionRequest {
    textDocument: TextDocumentIdentifier;
    // For instance "Printing All"
    name: string;
    value: boolean;
}
```

### `prover/resetPrintingOptions`
Removes all the printing flag overrides of the document.
The response is `null`.
Listen to [`prover/proofView`](#proverproofview) for the goals printed without the overrides.

```typescript
// @since 2.6.0
interface ResetPrintingOptionsRequest {
    textDocument: TextDocumentIdentifier;
}
```

### `prover/interpretToPoint`
Checks the document up to a given position.
The `proof.pointInterpretationMode` setting decides where checking stops:
- `0` (`Cursor`, default): after the last sentence that ends before the position.
- `1` (`NextCommand`): after the sentence that contains the position. Between two sentences, it behaves like `Cursor`.

The response is `null`, or a `RequestFailed` error if the document is not open.
The server responds when it starts the request, not when checking finishes.
If the document is still being parsed, the server waits until parsing finishes before it starts the request.

```typescript
// @since 2.6.x
interface InterpretToPointRequest {
    textDocument: VersionedTextDocumentIdentifier;
    // The position up to where Rocq should check
    position: Position;
}
```

Listen to [`prover/updateHighlights`](#proverupdatehighlights) for progress and to [`prover/proofView`](#proverproofview) for the goals.

### `prover/stepForward`
Checks one more sentence, after the last checked one.
The response is `null`, or a `RequestFailed` error if the document is not open.
The server responds when it starts the request, not when checking finishes.
If the document is still being parsed, the server waits until parsing finishes before it starts the request.

```typescript
// @since 2.6.x
interface StepForwardRequest {
    textDocument: VersionedTextDocumentIdentifier;
}
```

Listen to [`prover/moveCursor`](#provermovecursor) for the new position, [`prover/updateHighlights`](#proverupdatehighlights) for progress and [`prover/proofView`](#proverproofview) for the goals.

### `prover/stepBackward`
Moves back one sentence, before the last checked one.
The response is `null`, or a `RequestFailed` error if the document is not open.
The server responds when it starts the request, not when the step finishes.
If the document is still being parsed, the server waits until parsing finishes before it starts the request.

```typescript
// @since 2.6.x
interface StepBackwardRequest {
    textDocument: VersionedTextDocumentIdentifier;
}
```

Listen to [`prover/moveCursor`](#provermovecursor) for the new position, [`prover/updateHighlights`](#proverupdatehighlights) for progress and [`prover/proofView`](#proverproofview) for the goals.

### `prover/interpretToEnd`
Checks the whole document.
The response is `null`, or a `RequestFailed` error if the document is not open.
The server responds when it starts the request, not when checking finishes.
If the document is still being parsed, the server waits until parsing finishes before it starts the request.

```typescript
// @since 2.6.x
interface InterpretToEndRequest {
    textDocument: VersionedTextDocumentIdentifier;
}
```

Listen to [`prover/updateHighlights`](#proverupdatehighlights) for progress and to [`prover/proofView`](#proverproofview) for the goals.

### `prover/interrupt`
Stops the checking in progress for the document.
The server also cancels the `interpretToPoint`, `interpretToEnd`, `stepForward` and `stepBackward` requests of the document that wait for parsing to finish, and answers them with a `RequestCancelled` error.
The response is `null`, or a `RequestFailed` error if the document is not open.
The server responds when it receives the request, not when checking stops.

```typescript
// @since 2.6.x
interface InterruptRequest {
    textDocument: VersionedTextDocumentIdentifier;
}
```

## Rocq LSP Notifications

### Client to server

The following notifications are deprecated and will be removed.
Send the request with the same name instead:
- [`prover/interpretToPoint`](#proverinterprettopoint)
- [`prover/stepForward`](#proverstepforward)
- [`prover/stepBackward`](#proverstepbackward)
- [`prover/interpretToEnd`](#proverinterprettoend)
- [`prover/interrupt`](#proverinterrupt)

The notifications take the same parameters as the requests and have the same effect, but the server does not report errors.
Servers older than 2.6.x support only the notifications, and answer the requests with a `RequestFailed` error.
`prover/interrupt` is available since 2.5.0 and the others since 2.3.0.

### Server to client

The current list of notifications the server sends is the following:
- `prover/updateHighlights`: For providing highlights which reflect the current internal state of VsRocq
- `prover/proofView`:
- `prover/moveCursor`: To inform the client to move the cursor, for instance, when working in manual mode
- `prover/searchResult`: One result of a [`prover/search`](#proversearch) request
- `prover/blockOnError`: Checking stopped at an error
- `prover/debugMessage`: One line of the server's log

#### `prover/updateHighlights`
These highlights correspond to what traditionally has been coloured in, e.g. RocqIDE, to show what is being processed or what has been checked by Rocq.

``` typescript
// @since 2.3.0
interface UpdateHighlightsNotification {
    //Document identifier
    uri: Uri;
    // The ranges of lines of code currently being processed by the server
    processingRange: Range[];
    // The ranges of lines of code that have been processed by the server
    processedRange: Range[];
}
```

#### `prover/proofView`
Notifies the goals and messages at a sentence.

`request_id` is the id of the request that caused the view, if any.
A view can have no `request_id`, for example in `Continuous` mode when the server checks the document in the background, or after a deprecated notification such as [`prover/stepForward`](#client-to-server).

The `goals.ppmode` setting decides which fields the server fills:
- `"Pp"` (default): `proof` and `messages`, with [`PpString`](#common-types)s to display the goals with syntactic coloration. `pp_proof` is `null` and `pp_messages` is `[]`.
- `"String"`: `pp_proof` and `pp_messages`, with plain strings. `proof` is `null` and `messages` is `[]`.

```typescript
// A Rocq goal and its corresponding hypotheses
interface Goal {
    id: integer;
    name: Nullable<string>;
    goal: PpString;
    hypotheses: PpString[];
}

interface ProofViewGoals {
    goals: Goal[];
    shelvedGoals: Goal[];
    givenUpGoals: Goal[];
    unfocusedGoals: Goal[];
}

// Values of the LSP DiagnosticSeverity
enum MessageSeverity {
    Error = 1,
    Warning = 2,
    Information = 3
}
type RocqMessage = [MessageSeverity, PpString];

interface StringHypothesis {
    ids: string[];
    body: Nullable<string>;
    _type: string;
}

interface StringGoal {
    id: integer;
    name: Nullable<string>;
    goal: string;
    hypotheses: StringHypothesis[];
}

interface StringProofViewGoals {
    goals: StringGoal[];
    shelvedGoals: StringGoal[];
    givenUpGoals: StringGoal[];
    unfocusedGoals: StringGoal[];
}

// @since 2.3.0
interface ProofViewNotification {
    // @since 2.6.x
    // The id of the request that caused this notification, if any
    request_id?: integer | string;
    // @since 2.6.x
    uri: Uri;
    // The range of the sentence the goals belong to
    range: Range;
    // "Pp" mode. null when no proof is open after the sentence at range,
    // or when computing the goals takes more than 1 s
    proof: Nullable<ProofViewGoals>;
    messages: RocqMessage[];
    // "String" mode. null in the same cases as proof
    pp_proof: Nullable<StringProofViewGoals>;
    pp_messages: [MessageSeverity, string][];
}
```

#### `prover/moveCursor`
Sent after a [`prover/stepForward`](#proverstepforward) or [`prover/stepBackward`](#proverstepbackward), and when checking stops at an error with `proof.block` set.

```typescript
// @since 2.3.0
interface MoveCursorNotification {
    // @since 2.6.x
    // The id of the request that caused this notification, if any
    request_id?: integer | string;
    uri: Uri;
    range: Range;
}
```

#### `prover/searchResult`
Sent once per result of a [`prover/search`](#proversearch) request.

```typescript
// @since 2.3.0
interface SearchRocqResult {
    // The id of the search request this result belongs to
    id: string;
    // The name of the relevant search result (theorem or lemma or etc... in Rocq)
    name: PpString;
    // The statement of the relevant search result
    statement: PpString;
}
```

#### `prover/blockOnError`
Sent when checking stops at an error, with `proof.block` set.
The range is the range of the sentence that failed.
The server also sends [`prover/moveCursor`](#provermovecursor) to the location of the error.

```typescript
// @since 2.3.0
interface BlockOnErrorNotification {
    // @since 2.6.x
    // The id of the request that caused this notification, if any
    request_id?: integer | string;
    uri: Uri;
    range: Range;
}
```

#### `prover/debugMessage`
One line of the server's log.
Info and error lines are always sent.
Debug lines are sent only for the components enabled with the server's `-vsrocq-d` option.

```typescript
// @since 2.3.0
interface DebugMessageNotification {
    message: string;
}
```


## Configuration

The server reads its settings from the `initializationOptions` of the `initialize` request,
and from the `settings` of `workspace/didChangeConfiguration` notifications.
Both carry a `Configuration` object, described below.

**Every field is optional**: a missing field (or a missing object) takes the default value shown
in the comments, which is also what the server uses when the client sends no `initializationOptions`
at all. Unknown fields are ignored, so a client may send settings meant for a newer server.
Since an unknown field is often a typo, the server reports them with a `window/showMessage`
warning, e.g. `Ignoring unknown settings: proof.mod` (once, until the set of unknown fields changes).
The settings used only by the VSCode client (`path`, `args`, `goals.auto`, `goals.display`,
`goals.maxDepth`, `proof.cursor`, `proof.display-buttons`) are not reported.

A field with an ill-typed value is an error:
- `initialize` gets an `InvalidParams` (-32602) error response naming the offending value;
- a `workspace/didChangeConfiguration` is ignored (the previous settings are kept)
  and the server sends a `window/showMessage` error.

`workspace/didChangeConfiguration` replaces all the settings: the fields it omits go back to
their defaults, they do not keep their previous value.

### Settings for checking proofs

```typescript

enum DelegationMode {
    none: "None",
    skip: "Skip",
    delegate: "Delegate"
}

enum Mode {
    Manual: 0,
    Continuous
}

enum PointInterpretationMode {
    Cursor: 0,
    NextCommand
}

interface Proof {
    //Delegation mode, default "None"
    delegation?: DelegationMode
    //Number of workers if relevant, default 1
    workers?: int | null
    //Proof checking mode, default 0 (Manual)
    mode?: Mode
    //Stop checking at the first error, default true
    block?: bool
    //Where prover/interpretToPoint stops checking, default 0 (Cursor)
    pointInterpretationMode?: PointInterpretationMode
}

interface Interrupt {
    //Hovering and other queries preempt checking tasks, default false
    preempt?: bool
}

interface Memory {
    //Memory limit in GB before discarding the state of closed documents, default 4
    limit?: int
}
```

### Settings for `prover/proofView`

```typescript
// Ignored by the server
interface Messages {
    //default false
    full?: bool;
}

//diff mode, currently ignored by the server
enum DiffMode {
    On: "on",
    Off: "off",
    Removed: "removed"
}

interface Diff {
    //default "off"
    mode?: DiffMode
}

//Format of the goals in prover/proofView
enum PpMode {
    Pp: "Pp",
    String: "String"
}

//Config settings pertaining to prover/proofView
interface Goals {
    diff?: Diff
    messages?: Messages
    //default "Pp"
    ppmode?: PpMode
}
```

### Settings for lemma completions (experimental)
```typescript
enum RankingAlgorithm {
    SplitTypeIntersection = 0,
    StructuredSplitUnification
}

interface Completion {
    //default false
    enable?: bool
    //default 1 (StructuredSplitUnification)
    algorithm?: RankingAlgorithm
    //default 100
    unificationLimit?: int
    //default 5.0
    atomicFactor?: float
    //default 5.0
    sizeFactor?: float
}
```

### Settings for diagnostics

```typescript
interface Diagnostics {
    //Send diagnostics and highlights at all, default true
    enable?: bool
    //Also send Information diagnostics, default false
    full?: bool
}
```

### Configuration message

```typescript
interface Configuration {
    proof?: Proof
    goals?: Goals
    completion?: Completion
    diagnostics?: Diagnostics
    memory?: Memory
    interrupt?: Interrupt
}
```

## External Extension API

This section only applies to the VS Code extension, not to the language server.

VSRocq exposes a public API that allows third-party extensions to access live proof state updates without spawning their own language server instance.

The API is accessible via the VSCode extension API:

```typescript
const vsrocq = vscode.extensions.getExtension('rocq-prover.vsrocq');
const api = await vsrocq.activate();
```

The `getDocumentProofs(uri: vscode.Uri)` method returns all proof blocks of a given document:

```typescript
const response: DocumentProofsResponse = await api.getDocumentProofs(uri);
```

The response is the one of [`prover/documentProofs`](#proverdocumentproofs).

The `resetRocq(uri)` method resets the Rocq state for the specified document. Useful for resetting the proof state and forcing a document to reload its dependencies.

```typescript
// * dependencies of document at uri just changed *
const response: ResetRocqResponse = await api.resetRocq(uri);
```

The `onProofStateChanged` event fires every time the proof state updates, e.g., when the user steps through a proof.

```typescript
api.onProofStateChanged((pv: ProofViewNotification) => {
    // pv.proof.goals
    // pv.proof.shelvedGoals
    // pv.proof.givenUpGoals
    // pv.proof.unfocusedGoals
    // pv.messages (e.g. idtac output)
});
```

`pv.proof` is `null` when the cursor is outside a proof. Proof state data is provided as [`PpString`](#common-types).
