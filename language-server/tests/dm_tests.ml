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

[@@@warning "-27"]

let edit_text st ~start ~stop ~text =
  let doc = DocumentManager.Internal.document st in
  let doc = Document.raw_document doc in
  let start = RawDocument.position_of_loc doc start in
  let end_ = RawDocument.position_of_loc doc stop in
  let range = Lsp.Types.Range.{ start; end_ } in
  let st, events = DocumentManager.apply_text_edits st [(range, text)] in
  let todo = Sel.Todo.add Sel.Todo.empty events in
  handle_dm_events todo st

  let apply_text_edits st l =
    let st, events = DocumentManager.apply_text_edits st l in
    let todo = Sel.Todo.add Sel.Todo.empty events in
    handle_dm_events todo st


let insert_text st ~loc ~text =
  edit_text st ~start:loc ~stop:loc ~text

let%test_unit "parse.init" =
  let st, init_events = em_init_test_doc ~text:"Definition x := true. Definition y := false." in
  let doc = Document.raw_document @@ DocumentManager.Internal.document st in
  [%test_eq: int] (RawDocument.end_loc doc) 44;
  let sentences = Document.sentences @@ DocumentManager.Internal.document st in
  let positions = Stdlib.List.map (fun (s : Document.sentence) -> s.Document.start) sentences in
  [%test_eq: int list] positions [ 0; 22 ];
  check_no_diag st

let%test_unit "raw_document.line_count" =
  [%test_eq: int] (RawDocument.line_count (RawDocument.create "")) 1;
  [%test_eq: int] (RawDocument.line_count (RawDocument.create "first\nsecond\nthird")) 3;
  [%test_eq: int] (RawDocument.line_count (RawDocument.create "first\nsecond\n")) 3

let%test_unit "parse.insert" =
  let st, init_events = em_init_test_doc ~text:"Definition x := true. Definition y := false." in
  let st = insert_text st ~loc:0 ~text:"Definition z := 0. " in
  let sentences = Document.sentences_sorted_by_loc @@ DocumentManager.Internal.document st in
  let positions = Stdlib.List.map (fun (s : Document.sentence) -> s.Document.start) sentences in
  [%test_eq: int list] positions [ 0; 19; 41 ];
  check_no_diag st

let%test_unit "parse.squash" =
                                              (*          1         2         3         4         5         6         7*)
                                              (*01234567890123456789012345678901234567890123456789012345678901234567890*)
  let st, init_events = em_init_test_doc ~text:"Definition x := true. Definition y := false. Definition z := 0." in
  let st = edit_text st ~start:20 ~stop:21 ~text:"" in
  let doc = DocumentManager.Internal.document st in
  let sentences = Document.sentences_sorted_by_loc doc in
  let start_positions = Stdlib.List.map (fun (s : Document.sentence) -> s.Document.start) sentences in
  let stop_positions = Stdlib.List.map (fun (s : Document.sentence) -> s.Document.stop) sentences in
  [%test_eq: int list] start_positions [ 0; 44 ];
  [%test_eq: int list] stop_positions [ 43; 62 ];
  [%test_eq: int] (List.length (Document.parse_errors doc)) 1

let%test_unit "parse.empty_edits" =
  let st, init_events = em_init_test_doc ~text:"Definition x := true." in
  let st', events = DocumentManager.apply_text_edits st [] in
  [%test_eq: int] (List.length events) 0;
  [%test_eq: bool] (phys_equal st st') true

let%test_unit "parse.error_recovery" =
                                              (*          1         2         3         4         5         6         7*)
                                              (*01234567890123456789012345678901234567890123456789012345678901234567890*)
  let st, init_events = em_init_test_doc ~text:"## . Definition x := true. !! . Definition y := false." in
  let doc = DocumentManager.Internal.document st in
  let sentences = Document.sentences doc in
  let start_positions = Stdlib.List.map (fun (s : Document.sentence) -> s.Document.start) sentences in
  [%test_eq: int list] start_positions [ 0; 5; 26; 32 ];
  [%test_eq: int] (List.length (Document.parse_errors doc)) 2

let%test_unit "parse.extensions" =
                                              (*          1         2         3         4         5         6         7*)
                                              (*01234567890123456789012345678901234567890123456789012345678901234567890*)
  let st, init_events = em_init_test_doc ~text:"Notation \"## x\" := x (at level 1). Definition f (x : nat) := ##xx." in
  let sentences = Document.sentences @@ DocumentManager.Internal.document st in
  let start_positions = Stdlib.List.map (fun (s : Document.sentence) -> s.Document.start) sentences in
  [%test_eq: int list] start_positions [ 0; 35 ];
  check_no_diag st

let%test_unit "parse.invalidate_before_module" =
  let st, init_events = em_init_test_doc ~text:"Check nat. Module M := Nat." in
  let st, (s1, (s2, ())) = dm_parse st (P(P O)) in
  let events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in
  let doc = DocumentManager.Internal.document st in
  let st = apply_text_edits st [(Document.range_of_id doc s1.id, "")] in
  check_no_diag st

let%test_unit "exec.init" =
  let st, init_events = em_init_test_doc ~text:"Definition x := true. Definition y := false." in
  let events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in
  let ranges = (DocumentManager.executed_ranges st).processed in
  let positions = Stdlib.List.map (fun s -> s.Lsp.Types.Range.start.character) ranges in
  [%test_eq: int list] positions [ 0 ];
  let positions = Stdlib.List.map (fun s -> s.Lsp.Types.Range.end_.character) ranges in
  [%test_eq: int list] positions [ 44 ];
  check_no_diag st

let%test_unit "exec.require_error" =
  let st, init_events = em_init_test_doc ~text:"Require fuhidkgjh. Definition x := true." in
  let st, (s1, (s2, ())) = dm_parse st (E(P O)) in
  let events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in
  let ranges = (DocumentManager.executed_ranges st).processed in
  let positions = Stdlib.List.map (fun s -> s.Lsp.Types.Range.start.character) ranges in
  [%test_eq: int list] positions [ 18 ]

let%test_unit "step_forward.delete_observe_id" =
  let st, init_events = em_init_test_doc ~text:"Definition x := 3. Lemma foo : x = 3." in 
  let st, (s1, (s2, ())) = dm_parse st (P(P O)) in
  let events = DocumentManager.interpret_to_next () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in
  let events = DocumentManager.interpret_to_next () in
  let todo = Sel.Todo.(add todo events) in
  let st = handle_dm_events todo st in
  [%test_pred: sentence_id option] (Option.equal Stateid.equal (Some s2.id)) (DocumentManager.Internal.observe_id st);
  let doc = DocumentManager.Internal.document st in
  let st = apply_text_edits st [Document.range_of_id doc s2.id,""] in
  [%test_pred: sentence_id option] (Option.equal Stateid.equal (Some s1.id)) (DocumentManager.Internal.observe_id st)

let%test_unit "step_forward.expand_sentence_observe_id" =
  let st, init_events = em_init_test_doc ~text:"Definition x := 3. P." in 
  let st, (s1, (s2, ())) = dm_parse st (P(P O)) in
  let events = DocumentManager.interpret_to_next () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in
  let events = DocumentManager.interpret_to_next () in
  let todo = Sel.Todo.(add todo events) in
  let st = handle_dm_events todo st in
  [%test_pred: sentence_id option] (Option.equal Stateid.equal (Some s2.id)) (DocumentManager.Internal.observe_id st);
  let doc = DocumentManager.Internal.document st in
  let range = Document.range_of_id doc s2.id in
  let new_range = Lsp.Types.Range.{ start = range.end_; end_ = range.end_ } in
  let st = apply_text_edits st [new_range,"bar."] in
  [%test_pred: sentence_id option] (Option.equal Stateid.equal (Some s1.id)) (DocumentManager.Internal.observe_id st)

let%test_unit "step_forward.insert_space_after_sentence_observe_id" =
  let st, init_events = em_init_test_doc ~text:"Definition x := 3. P." in 
  let st, (s1, (s2, ())) = dm_parse st (P(P O)) in
  let events = DocumentManager.interpret_to_next () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in
  let events = DocumentManager.interpret_to_next () in
  let todo = Sel.Todo.(add todo events) in
  let st = handle_dm_events todo st in
  [%test_pred: sentence_id option] (Option.equal Stateid.equal (Some s2.id)) (DocumentManager.Internal.observe_id st);
  let doc = DocumentManager.Internal.document st in
  let range = Document.range_of_id doc s2.id in
  let new_range = Lsp.Types.Range.{ start = range.end_; end_ = range.end_ } in
  let st = apply_text_edits st [new_range," "] in
  [%test_pred: sentence_id option] (Option.equal Stateid.equal (Some s2.id)) (DocumentManager.Internal.observe_id st)

let%test_unit "step_forward.proof_view" =
  let st, init_events = em_init_test_doc ~text:"Definition x := 3. Lemma foo : x = 3." in 
  let st, (s1, (s2, ())) = dm_parse st (P(P O)) in
  let events = DocumentManager.interpret_to_next () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in
  let events = DocumentManager.interpret_to_next () in
  let todo = Sel.Todo.(add todo events) in
  let st = handle_dm_events todo st in
  let events = DocumentManager.interpret_to_next () in
  let todo = Sel.Todo.(add todo events) in
  let st = handle_dm_events todo st in
  [%test_pred: sentence_id option] (Option.equal Stateid.equal (Some s2.id)) (DocumentManager.Internal.observe_id st);
  let data = DocumentManager.Internal.get_proof st None in
  [%test_eq: bool] (Option.is_some data) true
  (* 
  let doc = DocumentManager.Internal.document st in
  let st = DocumentManager.apply_text_edits st [Document.range_of_id doc s2.id,""] in 
  [%test_pred: sentence_id option] (Option.equal Stateid.equal (Some s1.id)) (DocumentManager.Internal.observe_id st) *)

let%test_unit "step_forward.document_begin" =
  let st, init_events = em_init_test_doc ~text:"(* Some comment *)\nLemma foo : x = 3." in
  let st, (s1, ()) = dm_parse st (P O) in
  let events = DocumentManager.interpret_to_next () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in 
  [%test_pred: sentence_id option] (Option.equal Stateid.equal (Some s1.id)) (DocumentManager.Internal.observe_id st)

let%test_unit "step_backward.document_begin" =
  let st, init_events = em_init_test_doc ~text:"(* Some comment *)\nLemma foo : x = 3." in
  let st, (s1, ()) = dm_parse st (P O) in
  let events = DocumentManager.interpret_to_next () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in
  let todo = Sel.Todo.(add init_events events) in
  let events = DocumentManager.interpret_to_previous () in
  let todo = Sel.Todo.(add todo events) in
  let st = handle_dm_events todo st in
  [%test_eq: bool] (Option.is_none (DocumentManager.Internal.observe_id st)) true

(*
let%test_unit "exec.insert" =
  let st, events = init_test_doc ~text:"Definition x := true. Definition y := false." in
  (* let st = handle_dm_events events st in *)
  let st = DocumentManager.validate_document st in
  let events = DocumentManager.interpret_to_end in
  let st = insert_text st ~loc:0 ~text:"Definition z := 0. " in
  let st = DocumentManager.validate_document st in
  let events = DocumentManager.interpret_to_end in
  let ranges = (DocumentManager.executed_ranges st).processed in
  let positions = Stdlib.List.map (fun s -> s.Lsp.Types.Range.start.char) ranges in
  check_no_diag st;
  [%test_eq: int list] positions [ 0; 22 ]
  *)

(* The level-0-notation-not-closed warning exists since Rocq 9.2. *)
[%%if rocq = "8.18" || rocq = "8.19" || rocq = "8.20" || rocq = "9.0" || rocq = "9.1"]
[%%else]
let%test_unit "parse.feedback_attached_before_execution" =
  let st, _init_events = em_init_test_doc ~text:"Notation \"## x\" := x (at level 0)." in
  let st, (s1, ()) = dm_parse st (P O) in
  check_diag st [
    D (s1.id,Warning,".*level-0-notation-not-closed*")
  ]
[%%endif]

let%test_unit "edit.shift_warning_in_sentence" =
  let st, init_events = em_init_test_doc ~text:"#[deprecated(note = \"foo\", since = \"foo\")] Definition x := true. Definition y := x." in
  let st, (s1, (s2, ())) = dm_parse st (P(P O)) in
  let events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in
  check_diag st [
    D (s2.id,Warning,".*deprecated.*")
  ];
  let warning = Stdlib.List.hd @@ DocumentManager.all_diagnostics st in
  [%test_eq: int] 81 (warning.range.start.character);
  [%test_eq: int] 82 (warning.range.end_.character);
  let doc = DocumentManager.Internal.document st in
  let start = (Document.range_of_id doc s2.id).start in
  let range = Lsp.Types.Range.{ start; end_ = start } in
  let st = apply_text_edits st [range,"   "] in
  check_diag st [
    D (s2.id,Warning,".*deprecated.*")
  ];
  let warning = Stdlib.List.hd @@ DocumentManager.all_diagnostics st in
  [%test_eq: int] 84 (warning.range.start.character);
  [%test_eq: int] 85 (warning.range.end_.character)

let%test_unit "edit.shift_warning_before_sentence" =
  let st, init_events = em_init_test_doc ~text:"#[deprecated(note = \"foo\", since = \"foo\")] Definition x := true. Definition y := x." in
  let st, (s1, (s2, ())) = dm_parse st (P(P O)) in
  let events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in
  check_diag st [
    D (s2.id,Warning,".*deprecated.*")
  ];
  let warning = Stdlib.List.hd @@ DocumentManager.all_diagnostics st in
  [%test_eq: int] 81 (warning.range.start.character);
  [%test_eq: int] 82 (warning.range.end_.character);
  let st = edit_text st ~start:0 ~stop:0 ~text:"   " in
  check_diag st [
    D (s2.id,Warning,".*deprecated.*")
  ];
  let warning = Stdlib.List.hd @@ DocumentManager.all_diagnostics st in
  [%test_eq: int] 84 (warning.range.start.character);
  [%test_eq: int] 85 (warning.range.end_.character)

let%test_unit "edit.shift_error_in_sentence" =
  let st, init_events = em_init_test_doc ~text:"Definition x := true. Definition y := z." in
  let st, (s1, (s2, ())) = dm_parse st (P(P O)) in
  let events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in
  check_diag st [
    D (s2.id,Error,".*z was not found.*")
  ];
  let warning = Stdlib.List.hd @@ DocumentManager.all_diagnostics st in
  [%test_eq: int] 38 (warning.range.start.character);
  [%test_eq: int] 39 (warning.range.end_.character);
  let doc = DocumentManager.Internal.document st in
  let start = (Document.range_of_id doc s2.id).start in
  let range = Lsp.Types.Range.{ start; end_ = start } in
  let st = apply_text_edits st [range,"   "] in
  check_diag st [
    D (s2.id,Error,".*z was not found.*")
  ];
  let warning = Stdlib.List.hd @@ DocumentManager.all_diagnostics st in
  [%test_eq: int] 41 (warning.range.start.character);
  [%test_eq: int] 42 (warning.range.end_.character)

let%test_unit "edit.shift_error_before_sentence" =
  let st, init_events = em_init_test_doc ~text:"Definition x := true. Definition y := z." in
  let st, (s1, (s2, ())) = dm_parse st (P(P O)) in
  let events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in
  check_diag st [
    D (s2.id,Error,".*z was not found.*")
  ];
  let warning = Stdlib.List.hd @@ DocumentManager.all_diagnostics st in
  [%test_eq: int] 38 (warning.range.start.character);
  [%test_eq: int] 39 (warning.range.end_.character);
  let st = edit_text st ~start:0 ~stop:0 ~text:"   " in
  check_diag st [
    D (s2.id,Error,".*z was not found.*")
  ];
  let warning = Stdlib.List.hd @@ DocumentManager.all_diagnostics st in
  [%test_eq: int] 41 (warning.range.start.character);
  [%test_eq: int] 42 (warning.range.end_.character)

let%test_unit "edit.edit_non_root_observe_id_top" =
  let st, init_events = em_init_test_doc ~text:"Definition x := 1. Definition y := 2." in
  let st, (s1, (s2, ())) = dm_parse st (P(P O)) in
  let events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in
  let st = edit_text st ~start:0 ~stop:18 ~text:"Definition x := 3." in
  [%test_eq: bool] (DocumentManager.Internal.is_locally_executed st s2.id) false;
  [%test_eq: int option] (Option.map ~f:Stateid.to_int (DocumentManager.Internal.observe_id st)) None

let%test_unit "edit.edit_non_root_observe_id" =
  let st, init_events = em_init_test_doc ~text:"Definition x := 1. Definition y := 2. Definition z := 3." in
  let st, (s1, (s2, (s3, ()))) = dm_parse st (P(P(P O))) in
  let events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in
  let st = edit_text st ~start:19 ~stop:37 ~text:"Definition y := 4." in
  [%test_eq: bool] (DocumentManager.Internal.is_locally_executed st s3.id) false;
  [%test_eq: int option] (Option.map ~f:Stateid.to_int (DocumentManager.Internal.observe_id st))
    (Some (Stateid.to_int s1.id))

let%test_unit "documentProofs.theorem_without_proof" =
  let st, init_events = em_init_test_doc ~text:"Theorem foo : True. Ltac a := idtac. Abort." in
  let st, (s1, (s2, (s3, ()))) = dm_parse st (P(P(P O))) in
  let events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in
  let proofs = DocumentManager.get_document_proofs st in
  [%test_eq: int] (List.length proofs) 1

let%test_unit "documentProofs.theorem_without_proof_no_ltac" =
  let st, init_events = em_init_test_doc ~text:"Theorem foo : True. Abort." in
  let st, (s1, (s2, ())) = dm_parse st (P(P O)) in
  let events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in
  let proofs = DocumentManager.get_document_proofs st in
  [%test_eq: int] (List.length proofs) 1

let%test_unit "documentProofs.checked_statuses" =
  let text =
    "Theorem qed_proof : True. Proof. exact I. Qed. " ^
    "Theorem defined_proof : True. Proof. exact I. Defined. " ^
    "Theorem admitted_proof : True. Admitted. " ^
    "Theorem aborted_proof : True. Proof. exact I. Abort. " ^
    "Theorem incomplete_proof : True. Proof. exact I."
  in
  let st, init_events = em_init_test_doc ~text in
  let events = DocumentManager.interpret_to_end () in
  let st = handle_dm_events Sel.Todo.(add init_events events) st in
  let proofs = DocumentManager.get_document_proofs st in
  [%test_eq: int] (List.length proofs) 5;
  let check index expected_qed_type =
    let block = List.nth_exn proofs index in
    [%test_eq: bool]
      (Protocol.ProofState.proof_block_fully_checked block)
      true;
    [%test_eq: string option] (Protocol.ProofState.proof_block_qed_type block) expected_qed_type
  in
  check 0 (Some "Opaque");
  check 1 (Some "Defined");
  check 2 (Some "Axiom");
  check 3 (Some "Drop");
  check 4 None

(* Handles events until the first [Execute] of a run has been handled. That
   [Execute] sends its sentence to the prover thread, so the event left to
   continue the run is the [ExecutePromise] waiting for the result. The event
   type is abstract, so it is recognized by its printed form. *)
let handle_dm_events_until_first_execute todo st =
  let rec loop n todo st =
    if n <= 0 then failwith "no Execute event handled";
    match Sel.pop_timeout ~stop_after_being_idle_for:0.3 todo with
    | None, _ -> failwith "no Execute event handled"
    | Some ev, remaining ->
      let printed = Stdlib.Format.asprintf "%a" DocumentManager.pp_event ev in
      let { Types.state; events; _ } = DocumentManager.handle_event ev st in
      let st = Option.value_map state ~default:st ~f:fst in
      let todo = Sel.Todo.add remaining events in
      if String.is_substring printed ~substring:"ExecuteToLoc" then st, todo
      else loop (n-1) todo st
  in
  loop 100 todo st

let cancel_text = "Definition x := 0. Definition y := 1. Definition z := 2."

let%test_unit "cancel.edit_while_sentence_in_prover" =
  let st, init_events = em_init_test_doc ~text:cancel_text in
  let events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add init_events events) in
  let st, todo = handle_dm_events_until_first_execute todo st in
  let raw = DocumentManager.Internal.raw_document st in
  let end_ = RawDocument.position_of_loc raw (String.length cancel_text) in
  let st, events = DocumentManager.apply_text_edits st [Lsp.Types.Range.{ start = end_; end_ }, " "] in
  let st = handle_dm_events (Sel.Todo.add todo events) st in
  let st, (_, (s2, (s3, ()))) = dm_parse st (P(P(P O))) in
  [%test_eq: bool] (DocumentManager.Internal.is_locally_executed st s2.id) false;
  [%test_eq: bool] (DocumentManager.Internal.is_locally_executed st s3.id) false;
  (* A new run is not affected by the cancelled one. *)
  let st = handle_dm_events Sel.Todo.(add empty (DocumentManager.interpret_to_end ())) st in
  [%test_eq: bool] (DocumentManager.Internal.is_locally_executed st s3.id) true

let%test_unit "cancel.interpret_to_point_while_sentence_in_prover" =
  let st, init_events = em_init_test_doc ~text:cancel_text in
  let st, (s1, (s2, (s3, ()))) = dm_parse st (P(P(P O))) in
  let events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add init_events events) in
  let st, todo = handle_dm_events_until_first_execute todo st in
  let doc = DocumentManager.Internal.document st in
  let s1_end = (Document.range_of_id doc s1.id).end_ in
  let events = DocumentManager.interpret_to_position s1_end in
  let st = handle_dm_events (Sel.Todo.add todo events) st in
  [%test_eq: bool] (DocumentManager.Internal.is_locally_executed st s1.id) true;
  [%test_eq: bool] (DocumentManager.Internal.is_locally_executed st s2.id) false;
  [%test_eq: bool] (DocumentManager.Internal.is_locally_executed st s3.id) false

let%test_unit "cancel.interrupt_while_sentence_in_prover" =
  let st, init_events = em_init_test_doc ~text:cancel_text in
  let st, (_, (s2, (s3, ()))) = dm_parse st (P(P(P O))) in
  let events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add init_events events) in
  let st, todo = handle_dm_events_until_first_execute todo st in
  DocumentManager.interrupt_execution st;
  let st = handle_dm_events todo st in
  [%test_eq: bool] (DocumentManager.Internal.is_locally_executed st s2.id) false;
  [%test_eq: bool] (DocumentManager.Internal.is_locally_executed st s3.id) false

(* Synchronous ProverThread calls (used for proof views, hovers, queries...)
   used to leak one pipe each, until vsrocqtop crashed in Unix.select once a file descriptor reached FD_SETSIZE. *)
let%test_unit "proverThread.try_run.no_fd_leak" =
  if Stdlib.Sys.unix then begin
    let count_fds () = Stdlib.Array.length (Stdlib.Sys.readdir "/dev/fd") in
    let before = count_fds () in
    for _ = 1 to 100 do
      ignore
        (ProverThread.try_run ~doc_id:0 ~name:"fd_leak_test" ~timeout:5.0
           (fun () -> ()))
    done;
    let after = count_fds () in
    [%test_pred: int] (fun leaked -> leaked < 5) (after - before)
  end

let reports_highlights views = List.exists views ~f:(fun (v : Types.view_update) -> v.highlights)
let reports_diagnostics views = List.exists views ~f:(fun (v : Types.view_update) -> v.diagnostics)

let%test_unit "view_update.no_errors" =
  let st, init_events = em_init_test_doc ~text:"Definition x := 1. Definition y := 2." in
  let todo = Sel.Todo.(add init_events (DocumentManager.interpret_to_end ())) in
  let st, views = handle_dm_events_views todo st in
  check_no_diag st;
  [%test_eq: bool] true (reports_highlights views);
  (* "x is defined" is Info feedback, never shown as a diagnostic *)
  [%test_eq: bool] false (reports_diagnostics views)

let%test_unit "view_update.checking_error" =
  let st, init_events = em_init_test_doc ~text:"Definition x : nat := true. Definition y := 2." in
  let todo = Sel.Todo.(add init_events (DocumentManager.interpret_to_end ())) in
  let st, views = handle_dm_events_views todo st in
  [%test_pred: bool] (fun b -> b) (not (List.is_empty (DocumentManager.all_diagnostics st)));
  [%test_eq: bool] true (reports_diagnostics views)

let%test_unit "view_update.warning_feedback" =
  let st, init_events = em_init_test_doc ~text:"Set Silly. Definition y := 2." in
  let todo = Sel.Todo.(add init_events (DocumentManager.interpret_to_end ())) in
  let _st, views = handle_dm_events_views todo st in
  [%test_eq: bool] true (reports_diagnostics views)

let%test_unit "view_update.notice_feedback" =
  (* Notice is shown when diagnostics.full is set *)
  let st, init_events = em_init_test_doc ~text:"Check nat." in
  let todo = Sel.Todo.(add init_events (DocumentManager.interpret_to_end ())) in
  let _st, views = handle_dm_events_views todo st in
  [%test_eq: bool] true (reports_diagnostics views)

let%test_unit "view_update.updates_change_diagnostics" =
  let st, init_events = em_init_test_doc ~text:"Definition x := 1. Definition y : nat := true." in
  let todo = Sel.Todo.(add init_events (DocumentManager.interpret_to_end ())) in
  let st = handle_dm_events todo st in
  let st, (s1, (s2, ())) = dm_parse st (P(P O)) in
  let doc = DocumentManager.Internal.document st in
  let checked id = Option.value_exn (Option.value_exn (Document.get_sentence doc id)).Document.checked in
  let success = checked s1.id in
  let failure = checked s2.id in
  [%test_pred: bool] (fun b -> b) (Option.is_some (Document.error doc s2.id));
  let changes = CheckingManager.Internal.updates_change_diagnostics in
  [%test_eq: bool] false (changes doc []);
  [%test_eq: bool] false (changes (Document.set_unchecked doc s1.id) [ (s1.id, success) ]);
  [%test_eq: bool] false (changes doc [ (s1.id, success) ]);
  [%test_eq: bool] true (changes doc [ (s1.id, failure) ]);
  (* fixing an error removes its diagnostic *)
  [%test_eq: bool] true (changes doc [ (s2.id, success) ]);
  (* the new error may differ from the old one *)
  [%test_eq: bool] true (changes doc [ (s2.id, failure) ])

let%test_unit "view_update.step_backward_to_top" =
  (* Going back to Top emits no Observe: the move itself must refresh the
     highlights, which in Manual mode stop at the observe point *)
  let st, init_events = em_init_test_doc ~text:"Definition x := 1." in
  let todo = Sel.Todo.(add init_events (DocumentManager.interpret_to_next ())) in
  let st = handle_dm_events todo st in
  [%test_pred: bool] (fun b -> b) (Option.is_some (DocumentManager.Internal.observe_id st));
  let todo = Sel.Todo.(add empty (DocumentManager.interpret_to_previous ())) in
  let st, views = handle_dm_events_views todo st in
  [%test_pred: bool] (fun b -> b) (Option.is_none (DocumentManager.Internal.observe_id st));
  [%test_eq: bool] true (reports_highlights views)

let print st ~pattern =
  let doc = Document.raw_document @@ DocumentManager.Internal.document st in
  let pos = RawDocument.position_of_loc doc (RawDocument.end_loc doc) in
  DocumentManager.print st pos ~pattern
  |> Result.map ~f:(fun pp -> Yojson.Safe.to_string (Protocol.Printing.yojson_of_pp pp))
  |> Result.map_error ~f:(fun (e : Types.error) -> e.message)

let%test_unit "print" =
  let st, init_events = em_init_test_doc ~text:"Axiom ax : nat. Definition x := ax." in
  let events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add init_events events) in
  let st = handle_dm_events todo st in
  let contains s sub = String.is_substring s ~substring:sub in
  [%test_pred: (string, string) Result.t] (function Ok s -> contains s "x" && contains s "ax" | _ -> false)
    (print st ~pattern:"x");
  [%test_pred: (string, string) Result.t] (function Ok s -> contains s "ax" && contains s "nat" | _ -> false)
    (print st ~pattern:"Assumptions x.");
  [%test_pred: (string, string) Result.t] (function Ok s -> contains s "Printing Notations" | _ -> false)
    (print st ~pattern:"Options");
  [%test_pred: (string, string) Result.t] (function Ok s -> contains s "Coercions" && contains s "off" | _ -> false)
    (print st ~pattern:"Table Printing Coercions");
  [%test_pred: (string, string) Result.t] Result.is_error (print st ~pattern:"undefined_name");
  check_no_diag st

(* The character range and document of the definition of the identifier at [loc] *)
let definition_at st loc =
  let raw = Document.raw_document @@ DocumentManager.Internal.document st in
  let pos = RawDocument.position_of_loc raw loc in
  Option.map (DocumentManager.jump_to_definition st pos) ~f:(fun (range, file) ->
    (range.Lsp.Types.Range.start.character, range.end_.character), file)

let test_path = Lsp.Types.DocumentUri.to_path test_uri

let%test_unit "definition.same_document" =
  if DocumentManager.definition_supported then begin
                                                (*          1         2         3         4*)
                                                (*01234567890123456789012345678901234567890*)
    let st, init_events = em_init_test_doc ~text:"Definition x := true. Definition y := x." in
    let todo = Sel.Todo.(add init_events (DocumentManager.interpret_to_end ())) in
    let st = handle_dm_events todo st in
    check_no_diag st;
    [%test_eq: ((int * int) * string) option] (definition_at st 38) (Some ((11, 12), test_path))
  end

let%test_unit "definition.same_document_after_edit_above" =
  if DocumentManager.definition_supported then begin
    (* The edit moves the sentences without executing them again, so the
       location Rocq recorded for [foo] is outdated. The sentence declaring
       [foo] is parsed again, since the comment is just above it, so we do
       not know how far it moved: we give no location rather than a wrong one *)
                                                (*          1         2         3         4         5*)
                                                (*012345678901234567890123456789012345678901234567890*)
    let st, init_events = em_init_test_doc ~text:"Definition foo := true. Definition y := foo." in
    let todo = Sel.Todo.(add init_events (DocumentManager.interpret_to_end ())) in
    let st = handle_dm_events todo st in
    let st = edit_text st ~start:0 ~stop:0 ~text:"(* c *) " in
    check_no_diag st;
    [%test_eq: ((int * int) * string) option] (definition_at st 49) None
  end

let%test_unit "definition.same_document_after_edit_far_above" =
  if DocumentManager.definition_supported then begin
    (* The sentence declaring [foo] is moved by the edit, but not parsed again *)
                                                (*          1         2         3         4         5         6         7*)
                                                (*01234567890123456789012345678901234567890123456789012345678901234567890*)
    let st, init_events = em_init_test_doc ~text:"Definition a := true. Definition foo := true. Definition y := foo." in
    let todo = Sel.Todo.(add init_events (DocumentManager.interpret_to_end ())) in
    let st = handle_dm_events todo st in
    let st = edit_text st ~start:0 ~stop:0 ~text:"(* c *) " in
    check_no_diag st;
    [%test_eq: ((int * int) * string) option] (definition_at st 70) (Some ((41, 44), test_path))
  end

let%test_unit "definition.same_document_after_edit_inside" =
  if DocumentManager.definition_supported then begin
    (* The edit moves [foo] inside its sentence, which is not executed again:
       we give no location rather than a wrong one *)
                                                (*          1         2         3         4         5*)
                                                (*012345678901234567890123456789012345678901234567890*)
    let st, init_events = em_init_test_doc ~text:"Definition foo := true. Definition y := foo." in
    let todo = Sel.Todo.(add init_events (DocumentManager.interpret_to_end ())) in
    let st = handle_dm_events todo st in
    let st = edit_text st ~start:11 ~stop:11 ~text:"(* c *) " in
    check_no_diag st;
    [%test_eq: ((int * int) * string) option] (definition_at st 49) None
  end

let%test_unit "definition.same_document_constructor" =
  if DocumentManager.definition_supported then begin
                                                (*          1         2         3         4         5*)
                                                (*012345678901234567890123456789012345678901234567890*)
    let st, init_events = em_init_test_doc ~text:"Inductive t := A | B. Definition y := B." in
    let todo = Sel.Todo.(add init_events (DocumentManager.interpret_to_end ())) in
    let st = handle_dm_events todo st in
    check_no_diag st;
    [%test_eq: ((int * int) * string) option] (definition_at st 38) (Some ((19, 20), test_path))
  end

let check_restart_edit ~before ~edit:(old, text) ~errors =
  let st, init_events = em_init_test_doc ~text:before in
  let st = handle_dm_events Sel.Todo.(add init_events (DocumentManager.interpret_to_end ())) st in
  let start = String.substr_index_exn before ~pattern:old in
  let st = edit_text st ~start ~stop:(start + String.length old) ~text in
  let st = handle_dm_events Sel.Todo.(add empty (DocumentManager.interpret_to_end ())) st in
  let doc = DocumentManager.Internal.document st in
  [%test_eq: int] errors (List.length (Document.all_checking_errors doc))

let restart_text = "Lemma x : True. idtac. exact I. Restart. exact I. Qed. Check x."

let%test_unit "restart.edit_abandoned_step" =
  check_restart_edit ~before:restart_text ~edit:("idtac.", "fail.") ~errors:1

let%test_unit "restart.delete_abandoned_step" =
  check_restart_edit ~before:restart_text ~edit:("idtac. ", "") ~errors:0

let%test_unit "restart.insert_side_effect" =
  check_restart_edit ~before:restart_text ~edit:("idtac.", "idtac. Definition f := 0.") ~errors:2

let%test_unit "restart.remove_side_effect" =
  check_restart_edit ~before:"Lemma x : True. Definition f := 0. exact I. Restart. exact I. Qed. Check x." ~edit:("Definition f := 0.", "idtac.") ~errors:0

let%test_unit "restart.delete" =
  check_restart_edit ~before:restart_text ~edit:("Restart. ", "") ~errors:1

let%test_unit "restart.insert" =
  check_restart_edit ~before:"Lemma x : True. exact I. exact I. Qed. Check x." ~edit:("exact I. ", "exact I. Restart. ") ~errors:0

let%test_unit "restart.edit_opener" =
  check_restart_edit ~before:restart_text ~edit:("True", "False -> True") ~errors:4 (* both exact I, Qed, Check *)
