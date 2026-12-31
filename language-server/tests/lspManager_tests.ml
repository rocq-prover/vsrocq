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

let did_open text =
  let document = `Assoc [
    "uri", `String text_document_uri; "languageId", `String "rocq";
    "version", `Int 1; "text", `String text ] in
  Notification.create ~method_:"textDocument/didOpen" ~params:(`Assoc [ "textDocument", document ]) ()

let with_server f =
  let (ic, oc, _) as server =
    Unix.open_process_args_full server [| server |] (Unix.environment ()) in
  Stdlib.set_binary_mode_in ic true;
  Stdlib.set_binary_mode_out oc true;
  Exn.protect ~finally:(fun () -> ignore (Unix.close_process_full server : Unix.process_status))
    ~f:(fun () ->
      let capabilities = `Assoc [ "capabilities", `Assoc [] ] in
      send oc (Request (Request.create ~id:(`Int 1) ~method_:"initialize" ~params:capabilities ()));
      ignore (next_response ic : Response.t);
      f ic oc)

let text_document version =
  "textDocument", `Assoc [ "uri", `String text_document_uri; "version", version ]

(* Returns the result the server answers to a request, if any. Another request
   comes right after, so its response arrives first when the server does not
   answer. That way the test fails instead of blocking. That request is
   [prover/documentState] because the server also holds it during parsing, so
   the responses keep their order. *)
let result_of_request ?(open_document = false) ?params method_ =
  with_server (fun ic oc ->
    let document_state = `Assoc [ text_document (`Int 1) ] in
    if open_document then send oc (Notification (did_open "Definition x := 1."));
    send oc (Request (Request.create ~id:(`Int 2) ~method_ ?params ()));
    send oc (Request (Request.create ~id:(`Int 3) ~method_:"prover/documentState" ~params:document_state ()));
    match next_response ic with
    | { id = `Int 2; result } -> Some result
    | _ -> None)

let check_invalid_params ?params method_ ~message =
  match result_of_request ?params method_ with
  | None | Some (Ok _) -> failwith (method_ ^ " got no error")
  | Some (Error error) ->
    [%test_eq: bool] true Poly.(error.code = Response.Error.Code.InvalidParams);
    [%test_pred: string] (String.is_substring ~substring:message) error.message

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

let rec next_proof_view ic =
  let body = Stdlib.really_input_string ic (content_length ic 0) in
  match Packet.t_of_yojson (Yojson.Safe.from_string body) with
  | Packet.Notification { method_ = "prover/proofView"; params = Some params } -> params
  | _ -> next_proof_view ic

let%test_unit "interpretation requests: the server holds them while it parses" =
  let last_line = 299 in
  let text = String.concat_lines (List.init (last_line + 1) ~f:(Printf.sprintf "Definition x%d := 1.")) in
  let not_open = `Assoc [ "textDocument", `Assoc [ "uri", `String "file:///other.v"; "version", `Int 1 ] ] in
  List.iter interpretation_requests ~f:(fun (method_, params) ->
    if not (String.equal method_ "prover/interrupt") then
    with_server (fun ic oc ->
      send oc (Notification (did_open text));
      send oc (Request (Request.create ~id:(`Int 2) ~method_ ~params ()));
      (* The server answers this one right away, so its response comes first. *)
      send oc (Request (Request.create ~id:(`Int 3) ~method_:"prover/stepForward" ~params:not_open ()));
      let first = next_response ic in
      let second = next_response ic in
      if not Poly.(first.id = `Int 3 && second.id = `Int 2) then
        failwith (method_ ^ " was not held");
      if String.equal method_ "prover/interpretToEnd" then
        let line = Yojson.Safe.Util.(
          Structured.yojson_of_t (next_proof_view ic) |> member "range" |> member "end" |> member "line" |> to_int) in
        [%test_eq: int] line last_line))

let%test_unit "interpretation requests: an interrupt cancels the ones that wait for parsing" =
  let text = String.concat_lines (List.init 300 ~f:(Printf.sprintf "Definition x%d := 1.")) in
  let params = `Assoc [ text_document (`Int 1) ] in
  with_server (fun ic oc ->
    let request id method_ = send oc (Request (Request.create ~id:(`Int id) ~method_ ~params ())) in
    send oc (Notification (did_open text));
    request 2 "prover/interpretToEnd";
    request 3 "prover/documentState";
    request 4 "prover/interrupt";
    let first = next_response ic in
    let second = next_response ic in
    let third = next_response ic in
    match first, second, third with
    | { id = `Int 2; result = Error { code = RequestCancelled; _ } },
      { id = `Int 4; result = Ok `Null },
      { id = `Int 3; result = Ok _ } -> ()
    | _ -> failwith "expected only prover/interpretToEnd to be cancelled")

let%test_unit "proof view: it says which document it belongs to" =
  let check_uri method_ params =
    with_server (fun ic oc ->
      send oc (Notification (did_open "Definition x := 1."));
      send oc (Request (Request.create ~id:(`Int 2) ~method_ ~params:(`Assoc (text_document (`Int 1) :: params)) ()));
      let uri = Yojson.Safe.Util.member "uri" (Structured.yojson_of_t (next_proof_view ic)) in
      [%test_eq: string] (Yojson.Safe.to_string uri) (Yojson.Safe.to_string (`String text_document_uri)))
  in
  check_uri "prover/interpretToEnd" [];
  (* No sentence ends before this position, so the view is empty. *)
  check_uri "prover/interpretToPoint" [ position ]

let%test_unit "request id: the notifications include the id of the request that caused them" =
  with_server (fun ic oc ->
    let request id method_ params =
      let params = `Assoc (text_document (`Int 1) :: params) in
      send oc (Request (Request.create ~id ~method_ ~params ())) in
    let rec next_request_id notification =
      let body = Stdlib.really_input_string ic (content_length ic 0) in
      match Packet.t_of_yojson (Yojson.Safe.from_string body) with
      | Packet.Notification { method_; params = Some params } when String.equal method_ notification ->
        Yojson.Safe.to_string (Yojson.Safe.Util.member "request_id" (Structured.yojson_of_t params))
      | _ -> next_request_id notification
    in
    send oc (Notification (did_open "Definition x := 1.\nDefinition y := z."));
    request (`Int 7) "prover/stepForward" [];
    [%test_eq: string] (next_request_id "prover/moveCursor") "7";
    [%test_eq: string] (next_request_id "prover/proofView") "7";
    request (`Int 8) "prover/setPrintingOption" [ "name", `String "Printing All"; "value", `Bool true ];
    [%test_eq: string] (next_request_id "prover/proofView") "8";
    request (`String "a") "prover/interpretToEnd" [];
    [%test_eq: string] (next_request_id "prover/blockOnError") {|"a"|};
    [%test_eq: string] (next_request_id "prover/moveCursor") {|"a"|};
    (* A notification has no id, so what it causes has none either. *)
    let params = `Assoc [ text_document (`Int 1) ] in
    send oc (Notification (Notification.create ~method_:"prover/stepBackward" ~params ()));
    [%test_eq: string] (next_request_id "prover/moveCursor") "null")
