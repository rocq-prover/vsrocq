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

(* Backward compatibility with clients.

   Clients other than VsRocq for VSCode (e.g. Emacs, NeoVim) pass these
   settings as initializationOptions, and may lag behind the server. Hence:
   - every field MUST have a [@default], so that clients can omit it
     (each module's [default] is obtained by decoding [{}], so a missing
     [@default] makes the server fail at startup);
   - every record MUST be [@@yojson.allow_extra_fields], so that an older
     server accepts settings it does not know about yet;
   - never rename a field or change its type: add a new one instead. *)

open Ppx_yojson_conv_lib.Yojson_conv.Primitives

(* Decoding errors are reported as Of_yojson_error, so that the server can
   reply to the client with the offending piece of JSON *)
let invalid_value expected json =
  Ppx_yojson_conv_lib.Yojson_conv.of_yojson_error ("invalid value, expected " ^ expected) json

module DelegationMode = struct

type t = 
  | None
  | Skip 
  | Delegate 

let yojson_of_t = function
| None -> `String "None"
| Skip -> `String "Skip"
| Delegate -> `String "Delegate"

let t_of_yojson = function
| `String "None" -> None
| `String "Skip" -> Skip
| `String "Delegate" -> Delegate
| json -> invalid_value "\"None\", \"Skip\" or \"Delegate\"" json

end

module Mode = struct

  type t =
  | Continuous 
  | Manual
  [@@deriving yojson]
    
  let yojson_of_t = function
  | Manual -> `Int 0
  | Continuous -> `Int 1

  let t_of_yojson = function
  | `Int 0 -> Manual
  | `Int 1 -> Continuous
  | json -> invalid_value "0 (Manual) or 1 (Continuous)" json

end

module PointInterpretationMode = struct
  type t =
  | Cursor
  | NextCommand
  [@@deriving yojson]

  let yojson_of_t = function
  | Cursor -> `Int 0
  | NextCommand -> `Int 1

  let t_of_yojson = function
  | `Int 0 -> Cursor
  | `Int 1 -> NextCommand
  | json -> invalid_value "0 (Cursor) or 1 (NextCommand)" json
end

module Memory = struct

  type t = {
    limit: int [@default 4]; (** in GB *)
  } [@@deriving yojson] [@@yojson.allow_extra_fields]

  let default = t_of_yojson (`Assoc [])

end

module Interrupt = struct

  type t = {
    preempt: bool [@default false];
  } [@@deriving yojson] [@@yojson.allow_extra_fields]

  let default = t_of_yojson (`Assoc [])

end

module Proof = struct

  type t = {
    delegation: DelegationMode.t [@default DelegationMode.None];
    workers: int option [@default None];
    mode: Mode.t [@default Mode.Manual];
    block: bool [@default true];
    pointInterpretationMode: PointInterpretationMode.t [@default PointInterpretationMode.Cursor];
  } [@@deriving yojson] [@@yojson.allow_extra_fields]

  let default = t_of_yojson (`Assoc [])

end

module Goals = struct

  module Messages = struct

    type t = {
      full : bool [@default false];
    } [@@deriving yojson] [@@yojson.allow_extra_fields]

    let default = t_of_yojson (`Assoc [])

  end

  module Diff = struct

    module Mode = struct

      type t = On | Off | Removed

      let t_of_yojson = function
      | `String "on" -> On
      | `String "off" -> Off
      | `String "removed" -> Removed
      | json -> invalid_value "\"on\", \"off\" or \"removed\"" json

      let yojson_of_t = function
      | On -> `String "on"
      | Off -> `String "off"
      | Removed -> `String "removed"

    end

    type t = {
      mode: Mode.t [@default Mode.Off];
    } [@@deriving yojson] [@@yojson.allow_extra_fields]

    let default = t_of_yojson (`Assoc [])

  end

  module PrettyPrint = struct
    
    type t = String | Pp

    let t_of_yojson = function
    | `String "String" -> String
    | `String "Pp" -> Pp
    | json -> invalid_value "\"String\" or \"Pp\"" json

    let yojson_of_t = function
    | String -> `String "String"
    | Pp -> `String "Pp"

  end

  type t = {
    diff: Diff.t [@default Diff.default];
    messages: Messages.t [@default Messages.default];
    ppmode: PrettyPrint.t option [@yojson.option];
  } [@@deriving yojson] [@@yojson.allow_extra_fields]

  let default = t_of_yojson (`Assoc [])

end

module Completion = struct
  
  module RankingAlgoritm = struct

    type t = 
    | SplitTypeIntersection
    | StructuredSplitUnification
  
    let yojson_of_t = function  
    | SplitTypeIntersection -> `Int 0
    | StructuredSplitUnification -> `Int 1
  
    let t_of_yojson = function
    | `Int 0 -> SplitTypeIntersection
    | `Int 1 -> StructuredSplitUnification
    | json -> invalid_value "0 (SplitTypeIntersection) or 1 (StructuredSplitUnification)" json
  
  end

  type t = {
    enable: bool [@default false];
    algorithm: RankingAlgoritm.t [@default RankingAlgoritm.StructuredSplitUnification];
    unificationLimit: int [@default 100];
    atomicFactor: float [@default 5.]; (** Controls how highly specific types are prioritised over generics *)
    sizeFactor: float [@default 5.]; (** Controls how highly small types are prioritised over larger ones *)
  } [@@deriving yojson] [@@yojson.allow_extra_fields]

  let default = t_of_yojson (`Assoc [])

end

module Diagnostics = struct

  type t = {
    enable: bool [@default true]; (** Sets whether diagnostics like errors and highlighting are sent to the client at all. *)
    full: bool [@default false];
  } [@@deriving yojson] [@@yojson.allow_extra_fields]

  let default = t_of_yojson (`Assoc [])

end

type t = {
  proof: Proof.t [@default Proof.default];
  goals: Goals.t [@default Goals.default];
  completion: Completion.t [@default Completion.default];
  diagnostics: Diagnostics.t [@default Diagnostics.default];
  memory: Memory.t [@default Memory.default];
  interrupt: Interrupt.t [@default Interrupt.default];
} [@@deriving yojson] [@@yojson.allow_extra_fields]

(** The settings used when the client sends none *)
let default = t_of_yojson (`Assoc [])
