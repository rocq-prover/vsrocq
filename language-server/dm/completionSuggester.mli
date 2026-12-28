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

open Protocol
open CompletionItems

val is_in_attributes :
  Document.document ->
  int ->
  bool
(** [is_in_attributes doc loc] is true when [loc] is inside a [#[...]] attribute
    list, at a position where an attribute name can be completed. *)

val get_completions :
  Document.document ->
  Lsp.Types.Position.t ->
  Settings.Completion.t ->
  Vernacstate.t ->
  completion_item list
