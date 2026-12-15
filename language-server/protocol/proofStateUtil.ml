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

open Ppx_yojson_conv_lib.Yojson_conv.Primitives

type 'a hypothesis = {
  ids: string list;
  body: 'a option;
  _type: 'a;
} [@@deriving yojson]

type 'a goal = {
  id: int;
  name: string option;
  hypotheses: 'a hypothesis list;
  goal: 'a;
} [@@deriving yojson]

type 'a t = {
  goals: 'a goal list;
  shelvedGoals: 'a goal list;
  givenUpGoals: 'a goal list;
  unfocusedGoals: 'a goal list;
} [@@deriving yojson]

open Printer
module CompactedDecl = ProofState.CompactedDecl

let mk_pp_hyp ~of_pp env sigma decl =
  let pbody, typ = match decl with
    | CompactedDecl.LocalAssum (_, typ) ->
      None, typ
    | CompactedDecl.LocalDef (_,c,typ) ->
      (* Force evaluation *)
      let pb = pr_leconstr_env ~inctx:true env sigma c in
      let pb = if EConstr.isCast sigma c then Pp.surround pb else pb in
      Some pb, typ in
  let ids =
    List.map (fun id -> Pp.string_of_ppcmds @@ Ppconstr.pr_id id) (ProofState.get_ids decl) in
  let body = Option.map of_pp pbody in
  let typ = pr_letype_env env sigma typ in
  let _type = of_pp typ in
  {ids; body; _type}

[%%if rocq = "8.18" || rocq = "8.19" || rocq = "8.20" || rocq = "9.0" || rocq = "9.1"]
let goal_name = Names.Id.to_string
[%%else]
let goal_name = Libnames.string_of_path
[%%endif]

let mk_goal ~of_pp env sigma g =
  let EvarInfo evi = Evd.find sigma g in
  let env = Evd.evar_filtered_env env evi in
  let id = Evar.repr g in
  let name = Option.map goal_name (Evd.evar_ident g sigma) in
  let concl = match Evd.evar_body evi with
  | Evar_empty -> Evd.evar_concl evi
  | Evar_defined body -> Retyping.get_type_of env sigma body
  in
  let ccl =
    pr_letype_env ~goal_concl_style:true env sigma concl
  in
  let mk_hyp d =
    let Refl = EConstr.Unsafe.eq in
    mk_pp_hyp ~of_pp env sigma d
  in
  let hyps =
    List.rev_map mk_hyp
      (ProofState.compact sigma env) in
  {
    id;
    name;
    hypotheses = hyps;
    goal = of_pp ccl;
  }

let proof_of_state st =
  match st.Vernacstate.interp.lemmas with
  | None -> None
  | Some lemmas ->
    Some (lemmas |> Vernacstate.LemmaStack.with_top ~f:Declare.Proof.get)

let get_proof ~of_pp ?(printing = PrintingOptions.empty) st =
  Vernacstate.unfreeze_full_state st;
  PrintingOptions.apply printing;
  match proof_of_state st with
  | None -> None
  | Some proof ->
    let env = Global.env () in
    let proof_data = Proof.data proof in
    let b_goals = Proof.background_subgoals proof in
    let sigma = proof_data.sigma in
    let goals = List.map (mk_goal ~of_pp env sigma) proof_data.goals in
    let unfocusedGoals = List.map (mk_goal ~of_pp env sigma) b_goals in
    let shelvedGoals = List.map (mk_goal ~of_pp env sigma) (Evd.shelf sigma) in
    let givenUpGoals = List.map (mk_goal ~of_pp env sigma) (Evar.Set.elements @@ Evd.given_up sigma) in
    Some {
      goals;
      shelvedGoals;
      givenUpGoals;
      unfocusedGoals;
    }