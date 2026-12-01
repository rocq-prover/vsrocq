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
   axiom, because the worker does not send the proof term of a delegated
   proof back to the master (a known bug). *)
let%test_unit "exec: abstract in a transparent proof after a delegated proof" =
  let st, events = em_init_test_doc ~text:"Lemma x : True. exact I. Qed. Lemma y : True /\\ True. split; [exact x | abstract exact I]. Defined. Print Assumptions y. Check (x, y)." in
  let st, (s1, (s2, (s3, (s4, (s5, (s6, (s7, (s8, ())))))))) = dm_parse st (P(P(P(P(P(P(P(P O)))))))) in
  set_delegation_mode (DelegateProofsToWorkers { number_of_workers = 1 });
  let todo = Sel.Todo.(add events (DocumentManager.interpret_to_end ())) in
  let st = handle_dm_events todo st in
  check_no_processing st;
  check_diag st [
    D (s7.id,Information,"\\(Axioms\\|Closed under the global context\\)")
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
