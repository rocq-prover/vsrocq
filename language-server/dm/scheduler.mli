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

open Types

(** The scheduler is the component in charge of planning the execution of
    sentences. It also defines the task delegation strategy, and computes
    dependencies between tasks. Scheduling can be done incrementally. *)

type state
(** State for incremental schedule construction *)

val initial_state : state

type error_recovery_strategy =
  | RSkip
  | RAdmitted

type executable_sentence = {
  id : sentence_id;
  ast : Synterp.vernac_control_entry;
  raw_ast : Vernacexpr.vernac_control;
  (** The AST before its synterp phase, needed for delegation on Windows.
      See [Document.parsed_ast]. *)
  classif : Vernacextend.vernac_classification;
  synterp : Vernacstate.Synterp.t;
  error_recovery : error_recovery_strategy;
  qed_opener : sentence_id option;
  (* For the terminator (Qed, Defined) of a proof without side effects, the
     proof opener: the proof is declared in its state, as by the STM *)
}

type task =
  | Skip of { id: sentence_id; error: Pp.t option }
  | Block of { id: sentence_id; synterp : Vernacstate.Synterp.t; error: Pp.t Loc.located }
  | Exec of executable_sentence
  | OpaqueProof of { terminator: executable_sentence;
                     opener_id: sentence_id;
                     proof_using: Vernacexpr.section_subset_expr;
                     tasks : executable_sentence list; (* non empty list *)
                   }
  | Query of executable_sentence
  | RestartCurrentProof of { id: sentence_id; opener_id: sentence_id; synterp : Vernacstate.Synterp.t }
  (** Go back to the state after [opener_id], which opened the current proof *)

type schedule
(** Holds the dependencies among sentences and a schedule to evaluate all
    sentences *)

val initial_schedule : schedule

val schedule_errored_sentence : sentence_id -> Pp.t Loc.located -> Vernacstate.Synterp.t -> schedule -> schedule

val schedule_sentence : sentence_id * (Synterp.vernac_control_entry * Vernacexpr.vernac_control * Vernacextend.vernac_classification * Vernacstate.Synterp.t) -> state -> schedule -> state * schedule
(** Identifies the structure of the document and dependencies between sentences
    in order to easily compute the tasks to interpret the a sentence.
    Input sentence is None on parsing error. *)

val is_restart : Synterp.vernac_control_entry -> bool
(** The Restart command, without control prefixes such as Time or Fail *)

val task_for_sentence : schedule -> sentence_id -> sentence_id option * task
(** Finds the task to be performed and the state on which the task should run *)

val dependents : schedule -> sentence_id -> sentence_id_set
(** Computes what should be invalidated *)

val string_of_schedule : schedule -> string
