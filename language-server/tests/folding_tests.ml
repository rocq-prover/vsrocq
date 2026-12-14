(**************************************************************************)
(*                                                                        *)
(*                                 VSRocq                                 *)
(*                                                                        *)
(*                   Copyright INRIA and contributors                     *)
(*       (see version control and README file for authors & dates)        *)
(*                                                                        *)
(**************************************************************************)
(*                                                                        *)
(*   This file is distributed under the terms of the MIT License.         *)
(*   See LICENSE file.                                                    *)
(*                                                                        *)
(**************************************************************************)
open Base
open Dm
open Common

let folding_ranges_of text =
  let st, _init_events = em_init_test_doc ~text in
  DocumentManager.get_folding_ranges st

let document_symbols_of text =
  let st, _init_events = em_init_test_doc ~text in
  DocumentManager.get_document_symbols st

let cached_folding_entries st =
  DocumentManager.Internal.folding_entries st

let cached_folding_entries_exn st =
  match cached_folding_entries st with
  | Some entries -> entries
  | None -> failwith "expected cached folding entries"

let assert_no_cached_folding_entries st =
  [%test_eq: bool] (Option.is_none (cached_folding_entries st)) true

let assert_same_cached_folding_entries first second =
  match cached_folding_entries first, cached_folding_entries second with
  | Some first, Some second -> [%test_eq: bool] (phys_equal first second) true
  | _ -> failwith "expected cached folding entries"

let handle_events st events =
  handle_dm_events (Sel.Todo.add Sel.Todo.empty events) st

let first_sentence doc =
  match Document.sentences_sorted_by_loc doc with
  | sentence :: _ -> sentence
  | [] -> failwith "expected a parsed sentence"

(* Replaces the first sentence with its own text: the raw text does not change,
   but the document goes through a parse *)
let revalidate_same_raw st =
  let document = DocumentManager.Internal.document st in
  let s = first_sentence document in
  let text = RawDocument.string_in_range (Document.raw_document document) s.start s.stop in
  let document = Document.apply_text_edits document [Document.range_of_id document s.id, text] in
  let document, events = Document.validate_document document in
  let update = handle_d_events (Sel.Todo.add Sel.Todo.empty events) document in
  DocumentManager.Internal.validate_document st update

let children_of_symbol (symbol: Lsp.Types.DocumentSymbol.t) =
  match symbol.children with
  | None -> []
  | Some children -> children

let find_symbol name symbols =
  Stdlib.List.find_opt (fun (symbol: Lsp.Types.DocumentSymbol.t) -> Stdlib.(=) symbol.name name) symbols

let assert_symbol ?kind name symbols =
  match find_symbol name symbols with
  | None -> failwith (Printf.sprintf "missing document symbol %s" name)
  | Some symbol ->
    begin match kind with
    | None -> ()
    | Some kind -> [%test_eq: bool] Stdlib.(symbol.kind = kind) true
    end;
    symbol

let assert_symbol_detail name expected symbols =
  let symbol = assert_symbol name symbols in
  [%test_eq: string option] symbol.detail (Some expected)

let has_folding_range ?kind ~startLine ~endLine ranges =
  let matches_kind (range: Lsp.Types.FoldingRange.t) =
    match kind with
    | None -> true
    | Some kind -> Stdlib.(=) range.kind (Some kind)
  in
  Stdlib.List.exists (fun (range: Lsp.Types.FoldingRange.t) ->
    range.startLine = startLine && range.endLine = endLine && matches_kind range
  ) ranges

let count_folding_ranges ?kind ~startLine ~endLine ranges =
  let matches_kind (range: Lsp.Types.FoldingRange.t) =
    match kind with
    | None -> true
    | Some kind -> Stdlib.(=) range.kind (Some kind)
  in
  ranges
  |> Stdlib.List.filter (fun (range: Lsp.Types.FoldingRange.t) ->
    range.startLine = startLine && range.endLine = endLine && matches_kind range
  )
  |> Stdlib.List.length

let string_of_folding_range (range: Lsp.Types.FoldingRange.t) =
  let character = function
    | None -> "?"
    | Some character -> Int.to_string character
  in
  Printf.sprintf "%d:%s-%d:%s"
    range.startLine (character range.startCharacter) range.endLine (character range.endCharacter)

let string_of_folding_ranges ranges =
  ranges
  |> Stdlib.List.map string_of_folding_range
  |> Stdlib.String.concat ", "

let assert_has_folding_range ?kind ~startLine ~endLine ranges =
  if not (has_folding_range ?kind ~startLine ~endLine ranges) then
    failwith (Printf.sprintf "missing folding range %d-%d in [%s]"
      startLine endLine (string_of_folding_ranges ranges))

let%test_unit "folding.proof_starts_at_proof_command" =
  folding_ranges_of {|Lemma foo : True.
Proof.
  exact I.
Qed.|}
  |> assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:3

let%test_unit "folding.proof_without_proof_command_starts_at_first_tactic" =
  folding_ranges_of {|Lemma foo : True.
  exact I.
Qed.|}
  |> assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:2

let%test_unit "folding.defined_emits_proof_fold" =
  folding_ranges_of {|Lemma foo : True.
Proof.
  exact I.
Defined.|}
  |> assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:3

let%test_unit "folding.admitted_emits_proof_fold" =
  folding_ranges_of {|Lemma foo : True.
Proof.
Admitted.|}
  |> assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:2

let%test_unit "folding.abort_emits_proof_fold" =
  folding_ranges_of {|Lemma foo : True.
Proof.
Abort.|}
  |> assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:2

let%test_unit "folding.proof_multiline_dash_bullet_blocks" =
  let ranges = folding_ranges_of {|Lemma foo : True /\ True.
Proof.
  split.
  -
    exact I.
  -
    exact I.
Qed.|} in
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:7 ranges;
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:3 ~endLine:4 ranges;
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:5 ~endLine:6 ranges

let%test_unit "folding.proof_nested_bullet_blocks" =
  let ranges = folding_ranges_of {|Lemma foo : (True /\ True) /\ (True /\ True).
Proof.
  split.
  - split.
    +
      exact I.
    +
      exact I.
  - split.
    +
      exact I.
    +
      exact I.
Qed.|} in
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:3 ~endLine:7 ranges;
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:4 ~endLine:5 ranges;
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:6 ~endLine:7 ranges;
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:8 ~endLine:12 ranges

let%test_unit "folding.proof_curly_subproof" =
  let ranges = folding_ranges_of {|Lemma foo : True.
Proof.
  {
    exact I.
  }
Qed.|} in
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:5 ranges;
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:2 ~endLine:4 ranges

let%test_unit "folding.proof_nested_curly_subproofs" =
  let ranges = folding_ranges_of {|Lemma foo : True.
Proof.
  {
    {
      exact I.
    }
  }
Qed.|} in
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:2 ~endLine:6 ranges;
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:3 ~endLine:5 ranges

let%test_unit "folding.proof_mixed_bullets_and_curly_subproofs" =
  let ranges = folding_ranges_of {|Lemma foo : True /\ True.
Proof.
  split.
  -
    {
      exact I.
    }
  - exact I.
Qed.|} in
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:3 ~endLine:6 ranges;
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:4 ~endLine:6 ranges

let%test_unit "folding.incomplete_curly_subproof_closes_at_qed" =
  let ranges = folding_ranges_of {|Lemma foo : True.
Proof.
  {
    exact I.
Qed.|} in
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:2 ~endLine:3 ranges

let%test_unit "folding.incomplete_proof_closes_at_eof" =
  folding_ranges_of {|Lemma foo : True.
Proof.
  exact I.|}
  |> assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:2

let%test_unit "folding.incomplete_proof_bullet_closes_at_eof" =
  let ranges = folding_ranges_of {|Lemma foo : True /\ True.
Proof.
  split.
  -
    exact I.
  -
    exact I.|} in
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:6 ranges;
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:5 ~endLine:6 ranges

let%test_unit "folding.proof_bullets_follow_semantic_nesting" =
  let ranges = folding_ranges_of {|Lemma foo : (True /\ True) /\ (True /\ True).
Proof.
- split.
+ split.
+ exact I.
+ exact I.
- split.
+ exact I.
+ exact I.
Qed.|} in
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:9 ranges;
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:2 ~endLine:5 ranges;
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:6 ~endLine:8 ranges;
  [%test_eq: int]
    (count_folding_ranges ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:2 ~endLine:8 ranges)
    0

let%test_unit "folding.section" =
  folding_ranges_of {|Section S.
Definition x := true.
End S.|}
  |> assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:0 ~endLine:2

let%test_unit "folding.incomplete_section_closes_at_eof" =
  folding_ranges_of {|Section S.
Definition x := true.|}
  |> assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:0 ~endLine:1

let%test_unit "folding.module" =
  folding_ranges_of {|Module M.
Definition x := true.
End M.|}
  |> assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:0 ~endLine:2

let%test_unit "folding.atomic_module_does_not_capture_following_definition" =
  let text = {|Module A.
End A.
Module B := A.
Definition x := 0.|} in
  let ranges = folding_ranges_of text in
  [%test_eq: bool]
    (has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:2 ~endLine:3 ranges)
    false;
  let symbols = document_symbols_of text in
  let b = assert_symbol ~kind:Lsp.Types.SymbolKind.Class "B" symbols in
  [%test_eq: int] b.range.start.line 2;
  [%test_eq: int] b.range.end_.line 2;
  [%test_eq: int] (Stdlib.List.length (children_of_symbol b)) 0;
  ignore (assert_symbol ~kind:Lsp.Types.SymbolKind.Variable "x" symbols)

let%test_unit "folding.nested_section_module" =
  let ranges = folding_ranges_of {|Module M.
Section S.
Definition x := true.
End S.
End M.|} in
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:0 ~endLine:4 ranges;
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:3 ranges

(* The parser records comments only since Rocq 8.20. *)
[%%if rocq = "8.18" || rocq = "8.19"]
[%%else]
let%test_unit "folding.multiline_comment" =
  folding_ranges_of {|(* one
two *)
Check nat.|}
  |> assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Comment ~startLine:0 ~endLine:1
[%%endif]

let%test_unit "folding.single_line_ranges_filtered" =
  let ranges = folding_ranges_of {|Definition x := true.
(* comment *)|} in
  [%test_eq: int] (Stdlib.List.length ranges) 0

let%test_unit "folding_symbols.single_line_definition" =
  let symbols = document_symbols_of "Definition x := true." in
  let symbol = assert_symbol ~kind:Lsp.Types.SymbolKind.Variable "x" symbols in
  [%test_eq: int] symbol.range.start.line 0;
  [%test_eq: int] symbol.selectionRange.start.line 0

let%test_unit "folding.cache_shared_by_projections" =
  let st, _events = em_init_test_doc ~text:"Definition x := 0." in
  assert_no_cached_folding_entries st;
  ignore (DocumentManager.get_document_symbols st);
  let entries_after_symbols = cached_folding_entries_exn st in
  ignore (DocumentManager.get_folding_ranges st);
  let entries_after_ranges = cached_folding_entries_exn st in
  [%test_eq: bool] (phys_equal entries_after_symbols entries_after_ranges) true

let%test_unit "folding.cache_edit_invalidates_and_recomputes" =
  let st, _events = em_init_test_doc ~text:"Definition x := 0." in
  ignore (DocumentManager.get_document_symbols st);
  let entries_before_edit = cached_folding_entries_exn st in
  let document = DocumentManager.Internal.document st in
  let sentence = first_sentence document in
  let range = Document.range_of_id document sentence.id in
  let parsing_st, events = DocumentManager.apply_text_edits st [(range, "Definition y := 0.")] in
  assert_no_cached_folding_entries parsing_st;
  let parsing_symbols = DocumentManager.get_document_symbols parsing_st in
  ignore (assert_symbol ~kind:Lsp.Types.SymbolKind.Variable "x" parsing_symbols);
  assert_no_cached_folding_entries parsing_st;
  let st = handle_events parsing_st events in
  assert_no_cached_folding_entries st;
  let symbols = DocumentManager.get_document_symbols st in
  let entries_after_edit = cached_folding_entries_exn st in
  ignore (assert_symbol ~kind:Lsp.Types.SymbolKind.Variable "y" symbols);
  [%test_eq: bool] (Option.is_none (find_symbol "x" symbols)) true;
  [%test_eq: bool]
    (phys_equal entries_before_edit entries_after_edit)
    false

let%test_unit "document_manager.deferred_requests_survive_updates" =
  let st, _ = em_init_test_doc ~text:"Definition x := 0." in
  let request id = Jsonrpc.Request.create ~id:(`Int id) ~method_:"test" () in
  let first = request 1 and second = request 2 in
  let st = DocumentManager.defer_request first st in
  let st = DocumentManager.defer_request second st in
  let st, _ = DocumentManager.reset st in
  let selected, st = DocumentManager.take_deferred_requests
    (fun r -> Jsonrpc.Id.equal r.Jsonrpc.Request.id (`Int 1)) st in
  [%test_eq: int] (List.length selected) 1;
  [%test_eq: bool] (DocumentManager.has_deferred_requests st) true;
  let remaining, st = DocumentManager.take_deferred_requests (fun _ -> true) st in
  [%test_eq: bool]
    (match remaining with [r] -> Jsonrpc.Id.equal r.Jsonrpc.Request.id (`Int 2) | _ -> false) true;
  [%test_eq: bool] (DocumentManager.has_deferred_requests st) false

let%test_unit "document_manager.await_parsed_event" =
  let st, _events = em_init_test_doc ~text:"Definition x := 0." in
  let document = DocumentManager.Internal.document st in
  let sentence = first_sentence document in
  let range = Document.range_of_id document sentence.id in
  let parsing_st, _events =
    DocumentManager.apply_text_edits st [(range, "Definition y := 0.")]
  in
  let parsing_st, event = DocumentManager.await_parsed_event parsing_st in
  let parsed_event =
    match event with
    | Some event -> event
    | None -> failwith "expected parsed event"
  in
  let parsing_st, duplicate = DocumentManager.await_parsed_event parsing_st in
  [%test_eq: bool] (Option.is_none duplicate) true;
  let parsing_st, _ =
    DocumentManager.apply_text_edits parsing_st [(range, "Definition z := 0.")] in
  let parsing_st, events = DocumentManager.reset parsing_st in
  let parsing_st, duplicate = DocumentManager.await_parsed_event parsing_st in
  [%test_eq: bool] (Option.is_none duplicate) true;
  ignore (handle_events parsing_st events);
  let parsed_event = Sel.Event.map (fun () -> true) parsed_event in
  let lower_priority =
    Sel.now ~priority:PriorityManager.execution false
  in
  let ready, _remaining =
    Sel.pop_timeout ~stop_after_being_idle_for:0.3
      (Sel.Todo.add Sel.Todo.empty [lower_priority; parsed_event])
  in
  [%test_eq: bool option] ready (Some true)

let%test_unit "document_manager.release_parsed_event" =
  let st, _ = em_init_test_doc ~text:"Definition x := 0." in
  let st, _ = DocumentManager.reset st in
  let st, first = DocumentManager.await_parsed_event st in
  let first = Option.value_exn first in
  let st = DocumentManager.release_parsed_event st in
  let _st, second = DocumentManager.await_parsed_event st in
  [%test_eq: bool] (Option.is_some second) true;
  let ready, _ = Sel.pop_timeout ~stop_after_being_idle_for:0.3
    (Sel.Todo.add Sel.Todo.empty [Sel.Event.map (fun () -> true) first]) in
  [%test_eq: bool option] ready (Some true)

let%test_unit "document.stale_parse_event_ignored" =
  let first_st, _events = init_test_doc ~text:"Definition old := 0." in
  let first_doc = DocumentManager.Internal.document first_st in
  let _first_doc, events = Document.validate_document first_doc in
  let stale_event =
    let ready, _remaining =
      Sel.pop_timeout ~stop_after_being_idle_for:1.0
        (Sel.Todo.add Sel.Todo.empty events)
    in
    match ready with
    | Some event -> event
    | None -> failwith "expected parse event"
  in
  let second_st, _events = init_test_doc ~text:"Definition fresh := 0." in
  let second_doc = DocumentManager.Internal.document second_st in
  [%test_eq: bool] (Document.id first_doc <> Document.id second_doc) true;
  let resulting_doc, next_events, parsing_end =
    Document.handle_event second_doc stale_event
  in
  [%test_eq: bool] (phys_equal resulting_doc second_doc) true;
  [%test_eq: bool] (List.is_empty next_events) true;
  [%test_eq: bool] (Option.is_none parsing_end) true

let%test_unit "folding.cache_reset_invalidates_unchanged_text" =
  let st, _events = em_init_test_doc ~text:"Definition x := 0." in
  ignore (DocumentManager.get_document_symbols st);
  let entries_before_reset = cached_folding_entries_exn st in
  let reset_st, events = DocumentManager.reset st in
  assert_no_cached_folding_entries reset_st;
  let st = handle_events reset_st events in
  assert_no_cached_folding_entries st;
  ignore (assert_symbol ~kind:Lsp.Types.SymbolKind.Variable "x"
    (DocumentManager.get_document_symbols st));
  [%test_eq: bool]
    (phys_equal entries_before_reset (cached_folding_entries_exn st))
    false

let%test_unit "folding.cache_parse_commit_invalidates_same_raw" =
  let st, _events = em_init_test_doc ~text:"Definition x := 0." in
  ignore (DocumentManager.get_document_symbols st);
  let entries_before_revalidation = cached_folding_entries_exn st in
  let st = revalidate_same_raw st in
  assert_no_cached_folding_entries st;
  ignore (assert_symbol ~kind:Lsp.Types.SymbolKind.Variable "x"
    (DocumentManager.get_document_symbols st));
  [%test_eq: bool]
    (phys_equal entries_before_revalidation (cached_folding_entries_exn st))
    false

let%test_unit "folding.cache_survives_checking_update" =
  let st, _events = em_init_test_doc ~text:"Definition x := 0." in
  ignore (DocumentManager.get_document_symbols st);
  let checking_st = DocumentManager.reset_to_top st in
  assert_same_cached_folding_entries st checking_st;
  ignore (DocumentManager.get_folding_ranges checking_st);
  assert_same_cached_folding_entries st checking_st

let%test_unit "folding_symbols.incomplete_pending_proof" =
  let symbols = document_symbols_of "Lemma foo : True." in
  let symbol = assert_symbol ~kind:Lsp.Types.SymbolKind.Function "foo" symbols in
  [%test_eq: int] symbol.range.start.line 0;
  [%test_eq: int] symbol.range.end_.line 0;
  [%test_eq: int] symbol.selectionRange.start.line 0

let%test_unit "folding_symbols.multiline_declaration_detail_preview" =
  document_symbols_of {|Definition multi (x : nat) :
  nat :=
  x.|}
  |> assert_symbol_detail "multi" "Definition multi (x : nat) :…"

let%test_unit "folding_symbols.long_declaration_detail_preview" =
  let text = "Definition long (*" ^ Stdlib.String.make 120 'x' ^ "*) := 0." in
  let expected = Stdlib.String.sub text 0 97 ^ "…" in
  document_symbols_of text
  |> assert_symbol_detail "long" expected

let%test_unit "folding_symbols.short_declaration_detail_unchanged" =
  document_symbols_of "Definition short := 0."
  |> assert_symbol_detail "short" "Definition short := 0."

let%test_unit "folding_symbols.crlf_declaration_detail_preview" =
  document_symbols_of "Definition crlf :\r\n  nat := 0."
  |> assert_symbol_detail "crlf" "Definition crlf :…"

let%test_unit "folding_symbols.unicode_boundary_detail_preview" =
  let header = "Definition unicode (*" in
  let ascii_count = 97 - Stdlib.String.length header - 1 in
  let text = header ^ Stdlib.String.make ascii_count 'x' ^ "é" ^
    Stdlib.String.make 20 'y' ^ "*) := 0." in
  let expected = header ^ Stdlib.String.make ascii_count 'x' ^ "é…" in
  document_symbols_of text
  |> assert_symbol_detail "unicode" expected

let%test_unit "folding_symbols.nested_module_section_ranges" =
  let symbols = document_symbols_of {|Module M.
Section S.
Definition x := true.
End S.
End M.|} in
  let m = assert_symbol ~kind:Lsp.Types.SymbolKind.Class "M" symbols in
  [%test_eq: int] m.range.start.line 0;
  [%test_eq: int] m.range.end_.line 4;
  [%test_eq: int] m.selectionRange.start.line 0;
  [%test_eq: int] m.selectionRange.end_.line 0;
  let s = assert_symbol ~kind:Lsp.Types.SymbolKind.Class "S" (children_of_symbol m) in
  [%test_eq: int] s.range.start.line 1;
  [%test_eq: int] s.range.end_.line 3;
  [%test_eq: int] s.selectionRange.start.line 1;
  [%test_eq: int] s.selectionRange.end_.line 1;
  ignore (assert_symbol ~kind:Lsp.Types.SymbolKind.Variable "x" (children_of_symbol s))

let%test_unit "folding_symbols.constr_subexpressions_not_symbols" =
  let symbols = document_symbols_of {|Definition nested_match (b c : bool) :=
  match b with
  | true =>
      match c with
      | true => 1
      | false => 2
      end
  | false => 0
  end.|} in
  [%test_eq: int] (Stdlib.List.length symbols) 1;
  ignore (assert_symbol ~kind:Lsp.Types.SymbolKind.Variable "nested_match" symbols)

let%test_unit "folding_symbols.notation_folds_not_symbols" =
  let symbols = document_symbols_of {|Notation "## x" :=
  x
  (at level 0).|} in
  [%test_eq: int] (Stdlib.List.length symbols) 0

let%test_unit "folding.inductive_whole_declaration" =
  folding_ranges_of {|Inductive color :=
| Red
| Blue.|}
  |> assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:0 ~endLine:2

let%test_unit "folding.inductive_constructor_type" =
  let ranges = folding_ranges_of {|Inductive tree : Type :=
| Leaf : tree
| Node :
    tree ->
    tree ->
    tree.|} in
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:0 ~endLine:5 ranges;
  [%test_eq: bool] (Stdlib.List.exists (fun (range: Lsp.Types.FoldingRange.t) ->
    range.startLine > 0 && range.endLine = 5 && Stdlib.(=) range.kind (Some Lsp.Types.FoldingRangeKind.Region)
  ) ranges) true

let%test_unit "folding.record_whole_declaration" =
  folding_ranges_of {|Record box := {
  value : nat
}.|}
  |> assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:0 ~endLine:2

let%test_unit "folding.single_line_inductive_filtered" =
  let ranges = folding_ranges_of "Inductive color := Red | Blue." in
  [%test_eq: int] (Stdlib.List.length ranges) 0

let%test_unit "folding.module_type" =
  folding_ranges_of {|Module Type T.
Parameter x : nat.
End T.|}
  |> assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:0 ~endLine:2

let%test_unit "folding.require_multiline" =
  folding_ranges_of {|Require Import
  Coq.Init.Nat.|}
  |> assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:0 ~endLine:1

let%test_unit "folding.notation_multiline" =
  folding_ranges_of {|Notation "## x" :=
  x
  (at level 0).|}
  |> assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:0 ~endLine:2

let%test_unit "folding.extension_tab_indentation" =
  let ranges = folding_ranges_of "Ltac foo :=\n\tmatch goal with\n\t| |- True => exact I\n\tend." in
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:3 ranges;
  [%test_eq: int]
    (count_folding_ranges ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:3 ranges)
    1

let%test_unit "folding.definition_multiline_body" =
  let ranges = folding_ranges_of {|Definition f :=
  match true with
  | true => 0
  | false => 1
  end.|} in
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:4 ranges

let%test_unit "folding.theorem_multiline_statement" =
  let ranges = folding_ranges_of {|Theorem foo :
  True ->
  True.
Proof.
  exact (fun _ => I).
Qed.|} in
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:2 ranges;
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:3 ~endLine:5 ranges

let%test_unit "folding.fixpoint_multiline_body" =
  let ranges = folding_ranges_of {|Fixpoint length {A : Type} (xs : list A) : nat :=
  match xs with
  | nil => 0
  | cons _ xs' => S (length xs')
  end.|} in
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:4 ranges

let%test_unit "folding.definition_multiline_type_and_body" =
  let ranges = folding_ranges_of {|Definition complex_definition
  : forall A : Type,
    A -> A
  := fun A x =>
    match x with
    | y => y
    end.|} in
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:3 ~endLine:6 ranges;
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:4 ~endLine:6 ranges

let%test_unit "folding.theorem_multiline_quantified_statement" =
  let ranges = folding_ranges_of {|Theorem complex_theorem :
  forall A : Type,
  forall x : A,
    x = x.
Proof.
  intros A x.
  reflexivity.
Qed.|} in
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:3 ranges;
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:4 ~endLine:7 ranges

let%test_unit "folding.definition_nested_match_body" =
  let ranges = folding_ranges_of {|Definition nested_match (b c : bool) :=
  match b with
  | true =>
      match c with
      | true => 1
      | false => 2
      end
  | false => 0
  end.|} in
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:1 ~endLine:8 ranges;
  assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region ~startLine:3 ~endLine:6 ranges

(* A sentence moved by an edit above it keeps the AST parsed before the edit;
   its folds must still be at its current lines, before anything runs. *)
let%test_unit "folding.moved_sentence_folds_at_current_lines" =
  let text = "Definition a := 1.\nDefinition f (n : nat) :=\n  match n with\n  | 0 => 0\n  | _ => 1\n  end." in
  let insert = "Definition z := 0.\n" in
  let st, init_events = em_init_test_doc ~text in
  let st = handle_dm_events init_events st in
  let document = DocumentManager.Internal.document st in
  let start = RawDocument.position_of_loc (Document.raw_document document) 0 in
  let st, events = DocumentManager.apply_text_edits st [Lsp.Types.Range.create ~start ~end_:start, insert] in
  let st = handle_events st events in
  let expected = folding_ranges_of (insert ^ text) in
  [%test_eq: string] (string_of_folding_ranges expected) (string_of_folding_ranges (DocumentManager.get_folding_ranges st))

let%test_unit "folding.restart_closes_bullets_and_subproofs" =
  let ranges = folding_ranges_of {|Lemma foo : True /\ True.
Proof.
  split.
  -
    {
      exact I.
  Restart.
  split.
  -
    exact I.
  -
    exact I.
Qed.|} in
  let check = assert_has_folding_range ~kind:Lsp.Types.FoldingRangeKind.Region in
  check ~startLine:1 ~endLine:12 ranges;
  check ~startLine:3 ~endLine:5 ranges;
  check ~startLine:4 ~endLine:5 ranges;
  check ~startLine:8 ~endLine:9 ranges;
  check ~startLine:10 ~endLine:11 ranges
