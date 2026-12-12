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

let set_delegation_mode mode =
  ExecutionManager.(set_options { delegation_mode = mode; completion_options = { enable = false; unificationLimit = 100; algorithm = StructuredSplitUnification; atomicFactor = 5.; sizeFactor = 5. }; enableDiagnostics = true })

(* Skip mode must not publish the incomplete-proof error, nor Rocq >= 9.3's
   missing-proof-command warning, alongside the final Check. *)
let check_only_diag st spec =
  [%test_eq: int] 1 (List.length (DocumentManager.all_diagnostics st));
  check_diag st [spec]

let check_no_processing st =
  [%test_pred: Protocol.LspWrapper.Range.t list] List.is_empty
    (DocumentManager.executed_ranges st).Types.processing

let%test_unit "exec: finished proof" =
  let st, events = em_init_test_doc ~text:"Lemma x : True. trivial. Qed. Check x." in
  let st, (s1, (s2, (s3, (s4, ())))) = dm_parse st (P(P(P(P O)))) in
  let exec_events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add events exec_events) in
  let st = handle_dm_events todo st in
  check_diag st [
    D (s4.id,Information,".*True.*")
  ]

(* The private constants of [abstract] are declared with their bodies: the
   proof is declared in the state of its opener, as by the STM *)
let%test_unit "exec: abstract in a transparent proof" =
  let st, events = em_init_test_doc ~text:"Lemma x : True /\\ True. split; abstract exact I. Defined. Print Assumptions x." in
  let st, (s1, (s2, (s3, (s4, ())))) = dm_parse st (P(P(P(P O)))) in
  let exec_events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add events exec_events) in
  let st = handle_dm_events todo st in
  check_diag st [
    D (s4.id,Information,".*Closed under the global context.*")
  ]

let%test_unit "exec: abstract in an opaque proof" =
  let st, events = em_init_test_doc ~text:"Lemma x : True /\\ True. split; abstract exact I. Qed. Print Assumptions x." in
  let st, (s1, (s2, (s3, (s4, ())))) = dm_parse st (P(P(P(P O)))) in
  let exec_events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add events exec_events) in
  let st = handle_dm_events todo st in
  check_diag st [
    D (s4.id,Information,".*Closed under the global context.*")
  ]

(* A transparent proof is not delegated, so the master declares it in the
   state of its opener. *)
let%test_unit "exec: abstract in a transparent proof, delegation mode" =
  let st, events = em_init_test_doc ~text:"Lemma x : True /\\ True. split; abstract exact I. Defined. Print Assumptions x." in
  let st, (s1, (s2, (s3, (s4, ())))) = dm_parse st (P(P(P(P O)))) in
  set_delegation_mode (DelegateProofsToWorkers { number_of_workers = 1 });
  let todo = Sel.Todo.(add events (DocumentManager.interpret_to_end ())) in
  let st = handle_dm_events todo st in
  check_diag st [
    D (s4.id,Information,".*Closed under the global context.*")
  ];
  ExecutionManager.set_default_options ()

(* The opener of [y] follows a delegated proof, so its state holds [x].
   Only the private constant of [y] is checked: the master lists [x] as an
   axiom (or, since Rocq 9.4, as an opaque proof it cannot access), because
   the worker does not send the proof term of a delegated proof back to the
   master (a known bug). *)
let%test_unit "exec: abstract in a transparent proof after a delegated proof" =
  let st, events = em_init_test_doc ~text:"Lemma x : True. exact I. Qed. Lemma y : True /\\ True. split; [exact x | abstract exact I]. Defined. Print Assumptions y. Check (x, y)." in
  let st, (s1, (s2, (s3, (s4, (s5, (s6, (s7, (s8, ())))))))) = dm_parse st (P(P(P(P(P(P(P(P O)))))))) in
  set_delegation_mode (DelegateProofsToWorkers { number_of_workers = 1 });
  let todo = Sel.Todo.(add events (DocumentManager.interpret_to_end ())) in
  let st = handle_dm_events todo st in
  check_no_processing st;
  check_diag st [
    D (s7.id,Information,"\\(Axioms\\|Closed under the global context\\|Opaque proofs that could not be accessed\\)")
  ];
  let messages = List.map ~f:(fun d -> string_of_message d.Lsp.Types.Diagnostic.message) (DocumentManager.all_diagnostics st) in
  [%test_pred: string list]
    (List.for_all ~f:(fun m -> not (String.is_substring m ~substring:"y_subproof")))
    messages;
  check_diag st [
    D (s8.id,Information,".*True \\* (True /\\\\ True).*")
  ];
  ExecutionManager.set_default_options ()

(* An opaque proof in a section without [Proof using] is not delegated, so
   the master declares it in the state of its opener. *)
let%test_unit "exec: abstract in a section proof without Proof using, delegation mode" =
  let st, events = em_init_test_doc ~text:"Section S. Variable A : Prop. Hypothesis a : A. Lemma x : A /\\ True. split; [exact a | abstract exact I]. Qed. End S. Print Assumptions x." in
  let st, (s1, (s2, (s3, (s4, (s5, (s6, (s7, (s8, ())))))))) = dm_parse st (P(P(P(P(P(P(P(P O)))))))) in
  set_delegation_mode (DelegateProofsToWorkers { number_of_workers = 1 });
  let todo = Sel.Todo.(add events (DocumentManager.interpret_to_end ())) in
  let st = handle_dm_events todo st in
  check_diag st [
    D (s8.id,Information,".*Closed under the global context.*")
  ];
  ExecutionManager.set_default_options ()

let%test_unit "exec: finished proof skip" =
  let st, events = em_init_test_doc ~text:"Lemma x : True. trivial. Qed. Check x." in
  let st, (s1, (s2, (s3, (s4, ())))) = dm_parse st (P(P(P(P O)))) in
  set_delegation_mode SkipProofs;
  let exec_events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add events exec_events) in
  let st = handle_dm_events todo st in
  [%test_eq: int]
    0 (List.length (Document.all_checking_errors (DocumentManager.Internal.document st)));
  check_only_diag st (D (s4.id,Information,".*True.*"));
  ExecutionManager.set_default_options ()

[%%if rocq = "8.18" || rocq = "8.19" || rocq = "8.20" || rocq = "9.0" || rocq = "9.1" || rocq = "9.2" || rocq = "9.3"]

let%test_unit "exec: option overrides need Rocq 9.4" =
  [%test_eq: bool] true (Result.is_error (OptionOverrides.toggle_flag ["Mangle"; "Names"]))

[%%else]

let toggle key = Result.ok_or_failwith (OptionOverrides.toggle_flag key)
let toggle_debug name = Result.ok_or_failwith (OptionOverrides.toggle_debug_flag name)
let debug_flag name =
  Stdlib.List.find_map (fun (n, enabled, overridden) ->
    if String.equal n name then Some (enabled, overridden) else None)
    (OptionOverrides.debug_flags ())

let%test_unit "exec: option overrides" =
  let text = "Unset Mangle Names. Test Mangle Names. Set Debug \"-backtrace\". Test Debug." in
  let st, events = em_init_test_doc ~text in
  let st, (s1, (s2, (s3, (s4, ())))) = dm_parse st (P(P(P(P O)))) in
  [%test_eq: bool option] (Some true) (toggle ["Mangle"; "Names"]);
  let backtrace = Option.value_exn (Option.map ~f:fst (debug_flag "backtrace")) in
  [%test_eq: bool option] (Some (not backtrace)) (toggle_debug "backtrace");
  [%test_eq: (bool * bool) option] (Some (not backtrace, true)) (debug_flag "backtrace");
  let st = handle_dm_events Sel.Todo.(add events (DocumentManager.interpret_to_end ())) st in
  (* the overrides take precedence over the Unset and Set of the document,
     which still set the values saved in the states *)
  check_diag st [
    D (s2.id,Information,"Mangle Names is on (overridden, the value set by the commands is off)");
    D (s4.id,Information,".*-backtrace.*")
  ];
  [%test_eq: (bool * bool) option] (Some (not backtrace, true)) (debug_flag "backtrace");
  (* toggling again removes the overrides *)
  [%test_eq: bool option] None (toggle ["Mangle"; "Names"]);
  [%test_eq: bool option] None (toggle_debug "backtrace");
  [%test_eq: bool] false (Option.value_exn (Option.map ~f:snd (debug_flag "backtrace")));
  OptionOverrides.clear ()

(* Like [handle_dm_events], but also returns the events left, among which the
   feedback listener of the document, which later executions need *)
let rec run_events n todo st =
  if n <= 0 || Sel.Todo.is_empty todo then st, todo
  else match Sel.pop_timeout ~stop_after_being_idle_for:0.3 todo with
    | None, _ -> st, todo
    | Some ev, remaining ->
      let { Types.state; events; _ } = DocumentManager.handle_event ev st in
      let st = Option.value_map state ~default:st ~f:fst in
      run_events (n-1) (Sel.Todo.add remaining events) st
let run_events todo st = run_events 100 todo st

let%test_unit "exec: option overrides, removed before executing the next sentence" =
  (* Execute "Unset Mangle Names. Test Mangle Names." with Mangle Names
     overridden, remove the override, then append a third sentence and
     execute it: it starts from the state of the second sentence, which was
     computed with the override, and follows the document again *)
  let text = "Unset Mangle Names. Test Mangle Names." in
  let st, todo = em_init_test_doc ~text in
  [%test_eq: bool option] (Some true) (toggle ["Mangle"; "Names"]);
  let st, todo = run_events Sel.Todo.(add todo (DocumentManager.interpret_to_end ())) st in
  [%test_eq: bool option] None (toggle ["Mangle"; "Names"]);
  let raw = DocumentManager.Internal.raw_document st in
  let end_ = RawDocument.position_of_loc raw (String.length text) in
  let st, events = DocumentManager.apply_text_edits st [Lsp.Types.Range.{ start = end_; end_ }, " Test Mangle Names."] in
  let st, todo = run_events (Sel.Todo.add todo events) st in
  let st, (_, (s2, (s3, ()))) = dm_parse st (P(P(P O))) in
  let st, _ = run_events Sel.Todo.(add todo (DocumentManager.interpret_to_end ())) st in
  [%test_eq: bool] true (DocumentManager.Internal.is_locally_executed st s3.id);
  check_diag st [
    D (s2.id,Information,"Mangle Names is on (overridden, the value set by the commands is off)");
    D (s3.id,Information,"Mangle Names is off$")
  ];
  OptionOverrides.clear ()

let%test_unit "exec: option overrides, errors" =
  [%test_eq: bool] true (Result.is_error (OptionOverrides.toggle_flag ["No"; "Such"; "Option"]));
  (* not a flag *)
  [%test_eq: bool] true (Result.is_error (OptionOverrides.toggle_flag ["Printing"; "Width"]));
  [%test_eq: bool] true (Result.is_error (OptionOverrides.toggle_debug_flag "no-such-flag"))

[%%endif]

let%test_unit "exec: unfinished proof" =
  let st, events = em_init_test_doc ~text:"Lemma x : True. Qed. Check x." in
  let st, (s1, (s2, (s3, ()))) = dm_parse st (P(P(P O))) in
  let exec_events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add events exec_events) in
  let st = handle_dm_events todo st in
  let errors = Document.all_checking_errors (DocumentManager.Internal.document st) in
  [%test_eq: bool] true (1 = List.length errors);
  check_diag st [
    D (s2.id,Error,".*incomplete proof.*");
  ];
  check_diag st [
    D (s3.id,Information,".*True.*")
  ]

let%test_unit "exec: client fixture proof skip" =
  let text = "Lemma x : True.\nProof.\n  idtac.\n  apply foobar.\n  idtac.\nQed.\nCheck x." in
  let st, events = em_init_test_doc ~text in
  let st, (s1, (s2, (s3, (s4, (s5, (s6, (s7, ()))))))) =
    dm_parse st (P(P(P(P(P(P(P O))))))) in
  set_delegation_mode SkipProofs;
  let exec_events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add events exec_events) in
  let st = handle_dm_events todo st in
  let errors = Document.all_checking_errors (DocumentManager.Internal.document st) in
  [%test_eq: int] 0 (List.length errors);
  check_only_diag st (D (s7.id,Information,".*True.*"));
  ExecutionManager.set_default_options ()

let%test_unit "exec: unfinished proof skip" =
  let st, events = em_init_test_doc ~text:"Lemma x : True. Qed. Check x." in
  let st, (s1, (s2, (s3, ()))) = dm_parse st (P(P(P O))) in
  set_delegation_mode SkipProofs;
  let exec_events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add events exec_events) in
  let st = handle_dm_events todo st in
  [%test_eq: int]
    0 (List.length (Document.all_checking_errors (DocumentManager.Internal.document st)));
  check_only_diag st (D (s3.id,Information,".*True.*"));
  ExecutionManager.set_default_options ()

let%test_unit "exec: unfinished proof delegate" =
  let st, events = em_init_test_doc ~text:"Lemma x : True. Qed. Check x." in
  let st, (s1, (s2, (s3, ()))) = dm_parse st (P(P(P O))) in
  set_delegation_mode (DelegateProofsToWorkers { number_of_workers = 1 });
  let exec_events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add events exec_events) in
  let st = handle_dm_events todo st in
  check_diag st [
    D (s2.id,Error,".*incomplete proof.*")
  ];
  check_diag st [
    D (s3.id,Information,".*True.*")
  ];
  check_no_processing st;
  ExecutionManager.set_default_options ()

(* The delegated proof is the last task of the run, so nothing after it
   forwards the event that starts the worker. *)
let%test_unit "exec: unfinished proof delegate, qed last" =
  let st, events = em_init_test_doc ~text:"Lemma x : True. Proof. idtac. Qed." in
  let st, (s1, (s2, (s3, (s4, ())))) = dm_parse st (P(P(P(P O)))) in
  set_delegation_mode (DelegateProofsToWorkers { number_of_workers = 1 });
  let exec_events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add events exec_events) in
  let st = handle_dm_events todo st in
  check_diag st [
    D (s4.id,Error,".*incomplete proof.*")
  ];
  ExecutionManager.set_default_options ()

let%test_unit "exec: feedback after a delegated proof" =
  let st, events = em_init_test_doc ~text:"Lemma x : True. Qed." in
  let st, (s1, (s2, ())) = dm_parse st (P(P O)) in
  set_delegation_mode (DelegateProofsToWorkers { number_of_workers = 1 });
  let todo = Sel.Todo.(add events (DocumentManager.interpret_to_end ())) in
  let _ = handle_dm_events todo st in
  ExecutionManager.set_default_options ();
  (* The worker has exited, and the master's own feedback must not go to it *)
  let st, events = em_init_test_doc ~text:"Check nat." in
  let st, (s1, ()) = dm_parse st (P O) in
  let todo = Sel.Todo.(add events (DocumentManager.interpret_to_end ())) in
  let st = handle_dm_events todo st in
  check_diag st [
    D (s1.id,Information,".*Set.*")
  ]

let%test_unit "exec: delegated proof with tactics" =
  let st, events = em_init_test_doc ~text:"Lemma x : True. Proof. exact I. exact I. Qed. Check x." in
  let st, (s1, (s2, (s3, (s4, (s5, (s6, ())))))) = dm_parse st (P(P(P(P(P(P O)))))) in
  set_delegation_mode (DelegateProofsToWorkers { number_of_workers = 1 });
  let todo = Sel.Todo.(add events (DocumentManager.interpret_to_end ())) in
  let st = handle_dm_events todo st in
  check_diag st [
    D (s4.id,Error,".*No such goal.*")
  ];
  check_diag st [
    D (s6.id,Information,".*True.*")
  ];
  ExecutionManager.set_default_options ()

(* A proof with no steps gives the delegated job no tasks. *)
let%test_unit "exec: admitted proof delegate, no steps" =
  let st, events = em_init_test_doc ~text:"Lemma x : True. Admitted. Check x." in
  let st, (s1, (s2, (s3, ()))) = dm_parse st (P(P(P O))) in
  set_delegation_mode (DelegateProofsToWorkers { number_of_workers = 1 });
  let exec_events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add events exec_events) in
  let st = handle_dm_events todo st in
  check_no_processing st;
  check_diag st [
    D (s3.id,Information,".*True.*")
  ];
  ExecutionManager.set_default_options ()


let%test_unit "exec: unstarted proof" =
  let st, events = em_init_test_doc ~text:"Qed. Check nat." in
  let st, (s1, (s2, ())) = dm_parse st (P(P O)) in
  let exec_events = DocumentManager.interpret_to_end () in
  let todo = Sel.Todo.(add events exec_events) in
  let st = handle_dm_events todo st in
  check_diag st [
    D (s1.id,Error,".*No proof-editing in progress.*");
  ];
  check_diag st [
    D (s2.id,Information,".*Set.*")
  ]

(* Fails if any diagnostic is an error, listing the first line of each. *)
let check_no_error st =
  let errors = List.filter (DocumentManager.all_diagnostics st)
    ~f:(fun d -> Stdlib.(d.Lsp.Types.Diagnostic.severity = Some Lsp.Types.DiagnosticSeverity.Error)) in
  [%test_eq: string list] [] (List.map errors ~f:(fun d -> List.hd_exn (String.split_lines (string_of_message d.message))))

(* A sentence moved by an edit above it is not parsed again; its execution
   must still report locations in the current text, also inside a term. *)
let%test_unit "exec: error inside a moved sentence is at its current location" =
  let text = "Definition a := 1. Definition b := 2. Definition c := 1 + true." in
  let st, events = em_init_test_doc ~text in
  let st = handle_dm_events Sel.Todo.(add events (DocumentManager.interpret_to_end ())) st in
  let raw = Document.raw_document (DocumentManager.Internal.document st) in
  let range = Lsp.Types.Range.{ start = RawDocument.position_of_loc raw 16; end_ = RawDocument.position_of_loc raw 17 } in
  let st, events = DocumentManager.apply_text_edits st [range, "11"] in
  let st = handle_dm_events Sel.Todo.(add empty events) st in
  let st = handle_dm_events Sel.Todo.(add empty (DocumentManager.interpret_to_end ())) st in
  let errors = List.filter_map (DocumentManager.all_diagnostics st) ~f:(fun d ->
    if Stdlib.(d.Lsp.Types.Diagnostic.severity = Some Lsp.Types.DiagnosticSeverity.Error)
    then Some (d.range.start.character, d.range.end_.character) else None) in
  (* "true" is at 59-63 after the edit *)
  [%test_eq: (int * int) list] [59, 63] errors

(* Runs [text], replaces [start, stop) with [by], runs it again, and compares
   every diagnostic with a run of the final text from scratch. The todo is
   carried along, since it holds the listener for execution feedback. Messages
   of a run before an invalidation are kept next to the new ones, so equal
   diagnostics are counted once. *)
let check_exec_same_as_fresh ?(delegation = ExecutionManager.CheckProofsInMaster) ~text (start, stop, by) =
  set_delegation_mode delegation;
  Stdlib.Fun.protect ~finally:ExecutionManager.set_default_options @@ fun () ->
  let run text =
    let st, events = em_init_test_doc ~text in
    handle_dm_events_keep_todo Sel.Todo.(add events (DocumentManager.interpret_to_end ())) st in
  let diags st =
    List.map (DocumentManager.all_diagnostics st) ~f:(fun d ->
      let r = d.Lsp.Types.Diagnostic.range in
      Printf.sprintf "%d-%d %s" r.start.character r.end_.character
        (List.hd_exn (String.split_lines (string_of_message d.message))))
    |> List.dedup_and_sort ~compare:String.compare in
  let st, todo = run text in
  let raw = Document.raw_document (DocumentManager.Internal.document st) in
  let range = Lsp.Types.Range.{ start = RawDocument.position_of_loc raw start; end_ = RawDocument.position_of_loc raw stop } in
  let st, events = DocumentManager.apply_text_edits st [range, by] in
  let st, todo = handle_dm_events_keep_todo Sel.Todo.(add todo events) st in
  let st, _ = handle_dm_events_keep_todo Sel.Todo.(add todo (DocumentManager.interpret_to_end ())) st in
  let final = RawDocument.text (Document.raw_document (DocumentManager.Internal.document st)) in
  [%test_eq: string list] (diags (fst (run final))) (diags st)

let%test_unit "exec: warning inside a moved sentence is at its current location" =
  check_exec_same_as_fresh (16, 17, "11")
    ~text:"Definition a := 1. #[deprecated(since=\"x\")] Definition d := 1. Definition b := 2. Check d."

(* [Definition b] now runs after [Definition c]. It depended on the deleted
   Check, so it is checked again with the Check's dependents. *)
let%test_unit "exec: replace a query by a definition" =
  check_exec_same_as_fresh (19, 27, "Definition c := 3.")
    ~text:"Definition a := 1. Check a. Definition b := 2. Check c."

(* The parse error spans "Check (. Definition b := 2.". The edit turns it
   into two definitions before [Check c]. Nothing depended on the parse error,
   so [Check c] is checked again only as the sentence kept after an
   insertion. *)
let%test_unit "exec: replace a parse error by definitions" =
  check_exec_same_as_fresh (19, 27, "Definition c := 3.")
    ~text:"Definition a := 1. Check (. Definition b := 2. Check c."

(* Runs [text] to the end, inserts [insert] at location [at], and runs it again. *)
let insert_and_run ~text ~at ~insert =
  let st, events = em_init_test_doc ~text in
  let st = handle_dm_events Sel.Todo.(add events (DocumentManager.interpret_to_end ())) st in
  let raw = Document.raw_document (DocumentManager.Internal.document st) in
  let p = RawDocument.position_of_loc raw at in
  let st, events = DocumentManager.apply_text_edits st [Lsp.Types.Range.create ~start:p ~end_:p, insert] in
  let st = handle_dm_events Sel.Todo.(add empty events) st in
  handle_dm_events Sel.Todo.(add empty (DocumentManager.interpret_to_end ())) st

let%test_unit "exec: sentence after an inserted definition checked again" =
  check_no_error (insert_and_run ~text:"Definition a := 1. Check x." ~at:19 ~insert:"Definition x := 0. ")

let%test_unit "exec: qed checked again after a step inserted before it" =
  check_no_error (insert_and_run ~text:"Lemma x : True. Proof. Qed." ~at:23 ~insert:"exact I. ")

let run_to_end text spec =
  let st, events = em_init_test_doc ~text in
  let st, sentences = dm_parse st spec in
  let st = handle_dm_events Sel.Todo.(add events (DocumentManager.interpret_to_end ())) st in
  st, sentences

let check_errors st n =
  [%test_eq: int] n (List.length (Document.all_checking_errors (DocumentManager.Internal.document st)))

let%test_unit "exec: restart" =
  let text = "Lemma x : True /\\ True. Proof. split. Restart. split. - exact I. Restart. split. { exact I. Restart. exact (conj I I). Qed. Check x." in
  List.iter ExecutionManager.[CheckProofsInMaster; DelegateProofsToWorkers { number_of_workers = 1 }; SkipProofs] ~f:(fun mode ->
    set_delegation_mode mode;
    let st, events = em_init_test_doc ~text in
    let st = handle_dm_events Sel.Todo.(add events (DocumentManager.interpret_to_end ())) st in
    check_errors st 0);
  ExecutionManager.set_default_options ()

let%test_unit "exec: restart needs a whole new proof" =
  let st, (s1, (s2, (s3, (s4, ())))) = run_to_end "Lemma x : True. exact I. Restart. Qed." (P(P(P(P O)))) in
  check_errors st 1;
  check_diag st [ D (s4.id,Error,".*incomplete proof.*") ]

let%test_unit "exec: restart recovers from errors and reports them" =
  let st, (s1, (s2, (s3, (s4, (s5, ()))))) = run_to_end "Lemma x : True. apply foobar. Restart. exact I. Qed." (P(P(P(P(P O))))) in
  check_errors st 1;
  check_diag st [ D (s2.id,Error,".*foobar.*") ]

let%test_unit "exec: restart nested proof" =
  let st, _ = run_to_end "Set Nested Proofs Allowed. Lemma x : True. Lemma y : False -> True. idtac. Restart. intros f. exact I. Qed. exact I. Qed." (P(P(P(P(P(P(P(P(P(P O)))))))))) in
  check_errors st 0

let%test_unit "exec: restart of a proof that failed to start" =
  let st, (s1, (s2, (s3, ()))) = run_to_end "Lemma x : foobar. idtac. Restart." (P(P(P O))) in
  check_diag st [ D (s3.id,Error,".*Cannot restart.*") ]

let%test_unit "exec: restart of a nested proof that failed to start" =
  let st, (s1, (s2, (s3, (s4, ())))) = run_to_end "Set Nested Proofs Allowed. Lemma x : True. Lemma y : foobar. Restart." (P(P(P(P O)))) in
  check_diag st [ D (s4.id,Error,".*Cannot restart.*") ]

let%test_unit "exec: restart after a side effect" =
  let st, (s1, (s2, (s3, (s4, (s5, ()))))) = run_to_end "Lemma x : True. Definition f := 0. Restart. exact I. Qed." (P(P(P(P(P O))))) in
  check_errors st 1;
  check_diag st [ D (s3.id,Error,".*side effects.*") ]
