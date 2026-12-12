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
open Settings

type proof_statement [@@deriving yojson]

type proof_step [@@deriving yojson]

type proof_block [@@deriving yojson]

type t [@@deriving yojson]

val get_proof : ?printing:PrintingOptions.t -> previous:Vernacstate.t option -> Goals.Diff.Mode.t -> Vernacstate.t -> t option

(** A proof state made of goals that do not come from a proof, given by
    their id, name, hypotheses and conclusion: e.g. the holes of a definition,
    reported by a plugin in messages (see [CheckingManager.MessageGoals]). *)
val of_goals : (int * string option * Pp.t list * Pp.t) list -> t

val mk_proof_statement : string -> Lsp.Types.Range.t -> proof_statement
val mk_proof_step : string -> Lsp.Types.Range.t -> Printing.pp option -> proof_step
val mk_proof_block : proof_statement -> proof_step list -> Lsp.Types.Range.t -> string option -> bool -> proof_block

val proof_block_qed_type : proof_block -> string option
val proof_block_fully_checked : proof_block -> bool

[%%if rocq = "8.18" || rocq = "8.19" || rocq = "8.20" || rocq = "9.0" || rocq = "9.1" || rocq = "9.2"]
module CompactedDecl = Context.Compacted.Declaration
type compacted_context = EConstr.compacted_context
val get_ids : _ CompactedDecl.pt -> Names.Id.t list
[%%else]
module CompactedDecl = Ppconstr.CompactedDecl
type compacted_context = CompactedDecl.t list
val get_ids : CompactedDecl.t -> Names.Id.t list
[%%endif]

val compact : Evd.evar_map -> Environ.env -> compacted_context
