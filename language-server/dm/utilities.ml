(**************************************************************************)
(*                                                                        *)
(*                                 VSRocq                                  *)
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

let log = Log.mk_log "utilities"

let shift_loc ~start ~offset loc =
  let (loc_start, loc_stop) = Loc.unloc loc in
  if loc_start >= start then Loc.shift_loc offset offset loc
  else if loc_stop > start then Loc.shift_loc 0 offset loc
  else loc

let shift_1qf ~start ~offset q =
  let loc = Quickfix.loc q in
  let loc' = shift_loc ~start ~offset loc in
  if loc' == loc then q else Quickfix.make ~loc:loc' (Quickfix.pp q)

let shift_quickfix ~start ~offset qf =
  Option.Smart.map (CList.Smart.map (shift_1qf ~start ~offset)) qf

(* The quickfixes of a message are shifted with it, otherwise they would
   apply to the wrong part of the document after an edit above them *)
let shift_feedback ~start ~offset (level, oloc, qf, msg as feedback) =
  let oloc' = match oloc with
    | None -> oloc
    | Some loc ->
      let loc' = shift_loc ~start ~offset loc in
      if loc' == loc then oloc else Some loc'
  in
  let qf' = match shift_quickfix ~start ~offset (Some qf) with
    | Some qf' -> qf'
    | None -> qf
  in
  if oloc' == oloc && qf' == qf then feedback else (level, oloc', qf', msg)

let shift_checking_result ~start ~offset = function
  | Success _ | Failure ((None,_),_,_) as x -> x
  | (Failure ((Some loc,e),qf,st)) as x ->
      let loc' = shift_loc ~start ~offset loc in
      let qf' = shift_quickfix ~start ~offset qf in
      if loc' == loc && qf' == qf then x else Failure ((Some loc',e),qf',st)

(* Moves every location of a result by [offset] *)
let relocate_checking_result offset v =
  if offset = 0 then v else shift_checking_result ~start:0 ~offset v

let relocate_feedback offset fb =
  if offset = 0 then fb else shift_feedback ~start:0 ~offset fb

let doc_id = ref (-1)
let fresh_doc_id () = incr doc_id; !doc_id

let feedback_pipe_cleanup { rocq_feeder; sel_feedback_queue; sel_cancellation_handle } =
  Feedback.del_feeder rocq_feeder;
  Queue.clear sel_feedback_queue;
  Sel.Event.cancel sel_cancellation_handle

(** Returns the vernac state after the sentence *)
let get_vernac_state (checked : sentence_checking_result option) =
  match checked with
  | None -> log.debug (fun () -> "Cannot find state for get_vernac_state"); None
  | Some (Failure (_,_,None)) -> log.debug (fun () -> "State requested after error with no state"); None
  | Some (Success None) -> log.debug (fun () -> "State requested in a remotely checked state"); None
  | Some (Success (Some st))
  | Some (Failure (_,_, Some st)) -> Some st

[%%if rocq ="8.18" || rocq ="8.19"]
let vernacstate_synterp_parsing x = x.Vernacstate.synterp.Vernacstate.Synterp.parsing
[%%else]
let vernacstate_synterp_parsing x = Vernacstate.(Synterp.parsing x.synterp)
[%%endif]

let option_to_list = function
  | None -> []
  | Some x -> [x]

[%%if rocq = "8.18" || rocq = "8.19"]
let constrs_of_local_binder = function
  | Constrexpr.CLocalAssum (_, _, ty) -> [ty]
  | Constrexpr.CLocalDef (_, e, e_opt) -> e :: option_to_list e_opt
  | Constrexpr.CLocalPattern _ -> []
[%%else]
let constrs_of_local_binder = function
  | Constrexpr.CLocalAssum (_, _, _, ty) -> [ty]
  | Constrexpr.CLocalDef (_, _, e, e_opt) -> e :: option_to_list e_opt
  | Constrexpr.CLocalPattern _ -> []
[%%endif]

let rec drop_while p = function
  | [] -> []
  | x :: xs as l -> if p x then drop_while p xs else l
