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

open Ppx_yojson_conv_lib.Yojson_conv.Primitives

(* Printing flags set by the user from the client, for one document. Option
   values are part of the frozen Rocq state of each sentence, so these
   overrides are not stored in it: they are re-applied with [apply] every time
   a state is unfrozen to print something for the client (goals, queries,
   hovers), and to the state a document is reset to. *)

type printing_option = {
  name : string;
  value : bool;
  overridden : bool;
} [@@deriving yojson]

type t = (Goptions.option_name * bool) list

let empty = []

(* workaround for rocq-prover/rocq#23073 *)
[%%if rocq = "8.18" || rocq = "8.19" || rocq = "8.20" || rocq = "9.0" || rocq = "9.1"]
let set_extern_depth _ = ()
[%%else]
let set_extern_depth = PrintingFlags.set_extern_depth
[%%endif]
let depth : int option ref = ref None
let set_depth d =
  depth := d;
  set_extern_depth (match d with Some n when n > 0 -> Some n | _ -> None)

let is_empty overrides = overrides = [] && !depth = None

let key_of_name name = String.split_on_char ' ' name |> List.filter (fun s -> s <> "")

let name_of_key key = String.concat " " key

let is_printing_flag key { Goptions.opt_depr; opt_value } =
  match key, opt_depr, opt_value with
  | "Printing" :: _ :: _, None, Goptions.BoolValue _ -> true
  | _ -> false

let set overrides name value =
  let key = key_of_name name in
  match Goptions.OptionMap.find_opt key (Goptions.get_tables ()) with
  | Some st when is_printing_flag key st -> Ok ((key, value) :: List.remove_assoc key overrides)
  | _ -> Error ("Unknown printing flag: " ^ name)

(* Must be called right after unfreezing a Rocq state. Unfreezing is skipped
   when the state is the one last unfrozen, which is no longer true once an
   override has been applied: drop that cache, so that the next unfreeze
   restores the flags of the state, and the overrides never leak into the
   execution of a document or into another document. *)
let apply overrides =
  if not (is_empty overrides) then begin
    List.iter (fun (key, value) -> Goptions.set_bool_option_value key value) overrides;
    Option.iter (fun d ->
      let d = if d <= 0 then max_int else d in
      Goptions.set_int_option_value ["Printing"; "Depth"] (Some d)) !depth;
    Vernacstate.Interp.invalidate_cache ()
  end

(* The printing flags of the current Rocq state, [overrides] included *)
let list overrides =
  let add key st acc =
    match st.Goptions.opt_value with
    | Goptions.BoolValue value when is_printing_flag key st ->
      { name = name_of_key key; value; overridden = List.mem_assoc key overrides } :: acc
    | _ -> acc
  in
  List.rev @@ Goptions.OptionMap.fold add (Goptions.get_tables ()) []
