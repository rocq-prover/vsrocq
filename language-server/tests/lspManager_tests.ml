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
open Jsonrpc

(* [LspManager] is part of the [vsrocqtop] executable, so these tests start the
   server and send it messages directly. *)
let server =
  Stdlib.Filename.(concat parent_dir_name (concat "vsrocqtop" "vsrocqtop.exe"))

let send oc message =
  let body = Yojson.Safe.to_string (Packet.yojson_of_t message) in
  Stdlib.Printf.fprintf oc "Content-Length: %d\r\n\r\n%s%!" (String.length body) body

let rec content_length ic length =
  match String.strip (Stdlib.input_line ic) with
  | "" -> length
  | header ->
    let prefix = "Content-Length: " in
    let length =
      Option.value_map (String.chop_prefix header ~prefix) ~default:length ~f:Int.of_string in
    content_length ic length

let rec next_response ic =
  let body = Stdlib.really_input_string ic (content_length ic 0) in
  match Packet.t_of_yojson (Yojson.Safe.from_string body) with
  | Packet.Response response -> response
  | _ -> next_response ic

let text_document_uri = "file:///test.v"

let did_open =
  let document = `Assoc [
    "uri", `String text_document_uri; "languageId", `String "rocq";
    "version", `Int 1; "text", `String "Definition x := 1." ] in
  Notification.create ~method_:"textDocument/didOpen" ~params:(`Assoc [ "textDocument", document ]) ()

(* Returns the result the server answers to a request, if any. The [shutdown]
   request comes right after, so its response arrives first when the server does
   not answer. That way the test fails instead of blocking. *)
let result_of_request ?(open_document = false) ?params method_ =
  let (ic, oc, _) as server =
    Unix.open_process_args_full server [| server |] (Unix.environment ()) in
  Stdlib.set_binary_mode_in ic true;
  Stdlib.set_binary_mode_out oc true;
  Exn.protect ~finally:(fun () -> ignore (Unix.close_process_full server : Unix.process_status))
    ~f:(fun () ->
      let capabilities = `Assoc [ "capabilities", `Assoc [] ] in
      send oc (Request (Request.create ~id:(`Int 1) ~method_:"initialize" ~params:capabilities ()));
      if open_document then send oc (Notification did_open);
      send oc (Request (Request.create ~id:(`Int 2) ~method_ ?params ()));
      send oc (Request (Request.create ~id:(`Int 3) ~method_:"shutdown" ()));
      ignore (next_response ic : Response.t);
      match next_response ic with
      | { id = `Int 2; result } -> Some result
      | _ -> None)

let check_invalid_params ?params method_ ~message =
  match result_of_request ?params method_ with
  | None | Some (Ok _) -> failwith (method_ ^ " got no error")
  | Some (Error error) ->
    [%test_eq: bool] true Poly.(error.code = Response.Error.Code.InvalidParams);
    [%test_pred: string] (String.is_substring ~substring:message) error.message

let text_document version =
  "textDocument", `Assoc [ "uri", `String text_document_uri; "version", version ]

let position = "position", `Assoc [ "line", `Int 0; "character", `Int 0 ]

let%test_unit "malformed request: a missing field is named in the error" =
  let params = `Assoc [ text_document (`Int 1); "pattern", `String "nat" ] in
  check_invalid_params "prover/about" ~params ~message:"undefined: position"

let%test_unit "malformed request: a field of the wrong type gets an error" =
  let params = `Assoc [ text_document (`String "1"); position; "pattern", `String "nat" ] in
  check_invalid_params "prover/about" ~params ~message:"integer needed"

let%test_unit "malformed request: missing params get an error" =
  check_invalid_params "prover/about" ~message:"params are required"

let%test_unit "malformed request: a standard request gets an error too" =
  let params = `Assoc [ text_document (`Int 1) ] in
  check_invalid_params "textDocument/hover" ~params ~message:"undefined: position"

let interpretation_requests =
  let params = [ text_document (`Int 1) ] in
  [ "prover/interpretToPoint", `Assoc (position :: params);
    "prover/interpretToEnd", `Assoc params;
    "prover/stepForward", `Assoc params;
    "prover/stepBackward", `Assoc params;
    "prover/interrupt", `Assoc params ]

let%test_unit "interpretation requests: the server acknowledges them" =
  List.iter interpretation_requests ~f:(fun (method_, params) ->
    match result_of_request ~open_document:true ~params method_ with
    | Some (Ok `Null) -> ()
    | _ -> failwith (method_ ^ " was not acknowledged"))

let%test_unit "interpretation requests: a document that is not open gets an error" =
  List.iter interpretation_requests ~f:(fun (method_, params) ->
    match result_of_request ~params method_ with
    | Some (Error { message = "Document does not exist"; _ }) -> ()
    | _ -> failwith (method_ ^ " got no error"))
