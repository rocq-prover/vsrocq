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

let decode s = Settings.t_of_yojson (Yojson.Safe.from_string s)

let fails_to_decode s =
  match decode s with
  | _ -> false
  | exception Ppx_yojson_conv_lib.Yojson_conv.Of_yojson_error _ -> true

(* Clients may send any subset of the settings: in particular a new field
   without a [@default] would break this test *)
let%test "settings: empty object decodes to the default settings" =
  Stdlib.(decode "{}" = Settings.default)

let%test "settings: empty sub-objects decode to the default settings" =
  Stdlib.(decode {|{"proof":{},"goals":{"messages":{},"diff":{}},"completion":{},
                    "diagnostics":{},"memory":{},"interrupt":{}}|} = Settings.default)

let%test "settings: defaults match the server's behaviour without settings" =
  let open Settings in
  Stdlib.(default.proof.mode = Mode.Manual
    && default.proof.delegation = DelegationMode.None
    && default.proof.block
    && default.proof.pointInterpretationMode = PointInterpretationMode.Cursor
    && not default.goals.messages.full
    && not default.completion.enable
    && default.completion.unificationLimit = 100
    && not default.diagnostics.full
    && default.diagnostics.enable
    && default.memory.limit = 4)

let%test "settings: given fields are kept, missing ones are defaulted" =
  let s = decode {|{"proof":{"mode":1},"memory":{"limit":8}}|} in
  Stdlib.(s.proof.mode = Settings.Mode.Continuous
    && s.memory.limit = 8
    && s.proof = { Settings.default.proof with mode = Settings.Mode.Continuous }
    && s.goals = Settings.default.goals
    && s.completion = Settings.default.completion)

let%test "settings: unknown fields are ignored at every level" =
  Stdlib.(decode {|{"foo":1,"proof":{"foo":1},"goals":{"foo":1,"messages":{"foo":1},"diff":{"foo":1}},
                    "completion":{"foo":1},"diagnostics":{"foo":1},"memory":{"foo":1},
                    "interrupt":{"foo":1}}|} = Settings.default)

let%test "settings: ill-typed values are still rejected" =
  fails_to_decode {|{"proof":{"mode":"x"}}|}
  && fails_to_decode {|{"proof":{"delegation":"Sometimes"}}|}
  && fails_to_decode {|{"memory":{"limit":"lots"}}|}
