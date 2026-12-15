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

open Printing

type hypothesis = pp ProofStateUtil.hypothesis [@@deriving yojson]
type goal = pp ProofStateUtil.goal [@@deriving yojson]
type t = pp ProofStateUtil.t [@@deriving yojson]

let mk_pp_hyp env sigma decl = ProofStateUtil.mk_pp_hyp ~of_pp:pp_of_rocqpp env sigma decl
let goal_name = ProofStateUtil.goal_name
let mk_goal = ProofStateUtil.mk_goal ~of_pp:pp_of_rocqpp
let proof_of_state = ProofStateUtil.proof_of_state
let get_proof = ProofStateUtil.get_proof ~of_pp:pp_of_rocqpp
