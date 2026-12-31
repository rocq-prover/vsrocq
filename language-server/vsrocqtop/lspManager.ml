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

(** This toplevel implements an LSP-based server language for VsCode,
    used by the VsRocq extension. *)

open Lsp.Types
open Protocol
open Protocol.LspWrapper
open Protocol.ExtProtocol
open Dm.Types

[%%if rocq = "8.18" || rocq = "8.19" || rocq = "8.20" || rocq = "9.0" || rocq = "9.1" || rocq = "9.2"]
module CompactedDecl = Context.Compacted.Declaration
[%%else]
module CompactedDecl = Ppconstr.CompactedDecl
[%%endif]

let ( let@ ) f x = f x

let init_state : Vernacstate.t option ref = ref None
let get_init_state () =
  match !init_state with
  | Some st -> st
  | None -> CErrors.anomaly Pp.(str "Initial state not available")

type tab = { st : Dm.DocumentManager.state; visible : bool }

let states : (string, tab) Hashtbl.t = Hashtbl.create 39

let max_memory_usage  = ref (Settings.default.memory.limit * 1000000000)

let full_diagnostics = ref Settings.default.diagnostics.full
let full_messages = ref Settings.default.goals.messages.full


let log = Dm.Log.mk_log "lspManager"

let conf_request_id = max_int

[%%import "vsrocq_config.mlh"]

(* lsp 1.28 moved InitializeResult.create_serverInfo to ServerInfo.create *)
[%%if lsp < (1, 28, 0)]
let create_server_info = InitializeResult.create_serverInfo
[%%else]
let create_server_info = ServerInfo.create
[%%endif]

let server_info = create_server_info
  ~name:"vsrocq-language-server"
  ~version:"2.6.1"
  ()

type lsp_event =
  | Receive of Jsonrpc.Packet.t option
  | Send of Jsonrpc.Packet.t

type event =
 | LspManagerEvent of lsp_event
 | DocumentManagerEvent of { uri : DocumentUri.t; request_id : Jsonrpc.Id.t option; event : Dm.DocumentManager.event }
 | ResumeDeferredRequests of string
 | Notification of notification
 | LogEvent of Dm.Log.event

type events = event Sel.Event.t list

let lsp : event Sel.Event.t =
  Sel.On.httpcle ~priority:Dm.PriorityManager.lsp_message ~name:"lsp" Unix.stdin (function
    | Ok buff ->
      begin
        log.debug (fun () -> "UI req ready");
        try LspManagerEvent (Receive (Some (Jsonrpc.Packet.t_of_yojson (Yojson.Safe.from_string (Bytes.to_string buff)))))
        with
        | Jsonrpc.Json.Of_json (msg, json) ->
          log.error (fun () -> Printf.sprintf "cannot decode message, ignoring it: %s in %s" msg (Yojson.Safe.to_string json));
          LspManagerEvent (Receive None)
        | exn ->
          log.error (fun () -> Printf.sprintf "cannot parse message as JSON, ignoring it: %s" (Printexc.to_string exn));
          LspManagerEvent (Receive None)
      end
    | Error exn ->
        begin match exn with
        | End_of_file -> log.info (fun () -> "client closed the connection, exiting")
        | exn -> log.error (fun () -> Printf.sprintf "cannot read from the client, exiting: %s" (Printexc.to_string exn))
        end;
        (* do not remove this line otherwise the server stays running in some scenarios *)
        exit 0)


let output_json obj =
  let msg  = Yojson.Safe.to_string ~std:true obj in
  let size = String.length msg in
  let s = Printf.sprintf "Content-Length: %d\r\n\r\n%s" size msg in
  log.debug (fun () -> "sent: " ^ Yojson.Safe.pretty_to_string ~std:true obj);
  ignore(Unix.write_substring Unix.stdout s 0 (String.length s)) (* TODO ERROR *)

let cancel_deferred_requests pred st =
  let cancelled, st = Dm.DocumentManager.take_deferred_requests pred st in
  List.iter (fun request ->
    let response_error = Jsonrpc.Response.Error.make
      ~code:Jsonrpc.Response.Error.Code.RequestCancelled
      ~message:"Request cancelled" ()
    in
    output_json @@ Jsonrpc.Response.(yojson_of_t @@ error request.Jsonrpc.Request.id response_error)
  ) cancelled;
  if cancelled <> [] && not (Dm.DocumentManager.has_deferred_requests st) then
    Dm.DocumentManager.release_parsed_event st
  else st

let cancel_deferred_request id =
  Hashtbl.filter_map_inplace (fun _ ({ st } as tab) ->
    let st = cancel_deferred_requests (fun request ->
      Jsonrpc.Id.equal request.Jsonrpc.Request.id id) st in
    Some { tab with st }
  ) states

let ensure_parsed_event path st visible =
  let st, event = Dm.DocumentManager.await_parsed_event st in
  Hashtbl.replace states path { st; visible };
  match event with
  | None -> []
  | Some event -> [Sel.Event.map (fun () -> ResumeDeferredRequests path) event]

let output_notification ?request_id notif =
  let notif = Notification.Server.to_jsonrpc notif in
  let params =
    match request_id, notif.params with
    | Some id, Some (`Assoc fields) -> Some (`Assoc (("request_id", Jsonrpc.Id.yojson_of_t id) :: fields))
    | _, params -> params
  in
  output_json @@ Jsonrpc.Notification.yojson_of_t { notif with params }

let inject_dm_event ?request_id uri x : event Sel.Event.t =
  Sel.Event.map (fun event -> DocumentManagerEvent { uri; request_id; event }) x

let inject_notification x : event Sel.Event.t =
  Sel.Event.map (fun x -> Notification(x)) x

let inject_debug_event x : event Sel.Event.t =
  Sel.Event.map (fun x -> LogEvent x) x

let inject_dm_events ?request_id (uri,l) =
  List.map (inject_dm_event ?request_id uri) l

let inject_notifications l =
  List.map inject_notification l

let inject_debug_events l =
  List.map inject_debug_event l

let do_configuration settings =
  let open Settings in
  let open Dm.ExecutionManager in
  let delegation_mode =
    match settings.proof.delegation with
    | None     -> CheckProofsInMaster
    | Skip     -> SkipProofs
    | Delegate -> DelegateProofsToWorkers { number_of_workers = Option.default 1 settings.proof.workers }
  in
  Dm.ExecutionManager.set_options {
    delegation_mode;
    completion_options = settings.completion;
    enableDiagnostics = settings.diagnostics.enable;
  };
  full_diagnostics := settings.diagnostics.full;
  full_messages := settings.goals.messages.full;
  max_memory_usage := settings.memory.limit * 1000000000;
  Dm.CheckingManager.set_options {
    Dm.CheckingManager.check_mode = settings.proof.mode;
    block_on_first_error = settings.proof.block;
    point_interp_mode = settings.proof.pointInterpretationMode;
    pp_mode = Option.default Settings.Goals.PrettyPrint.Pp settings.goals.ppmode;
    diff_mode = Settings.Goals.Diff.Mode.Off;
    preempt = settings.interrupt.preempt;
    (* Diff mode is broken, cfr #1163 #1164 *)
    (* diff_mode := settings.goals.diff.mode; *)
  }

let send_configuration_request () =
  let id = `Int conf_request_id in
  let mk_configuration_item section =
    ConfigurationItem.({ scopeUri = None; section = Some section })
  in
  let items = List.map mk_configuration_item ["vsrocq"] in
  let req = Lsp.Server_request.(to_jsonrpc_request (WorkspaceConfiguration { items }) ~id) in
  Send (Request req)

let string_of_decoding_error exn json =
  let msg = match exn with Stdlib.Failure msg -> msg | exn -> Printexc.to_string exn in
  Printf.sprintf "%s in %s" msg (Yojson.Safe.to_string json)

let decode_settings json =
  match Settings.t_of_yojson json with
  | settings -> Ok settings
  | exception Ppx_yojson_conv_lib.Yojson_conv.Of_yojson_error (exn, json) ->
    Error (string_of_decoding_error exn json)
  | exception Yojson.Json_error msg -> Error msg

(* Unknown settings are ignored, but likely a typo: we warn the user, once
   per set of unknown settings since clients may send them on every change *)
let reported_unknown_settings = ref []

let warn_on_unknown_settings json settings : events =
  match Settings.unknown_fields json settings with
  | [] -> reported_unknown_settings := []; []
  | unknown ->
    let message = "Ignoring unknown settings: " ^ String.concat ", " unknown in
    log.info (fun () -> "warning: " ^ message);
    if unknown = !reported_unknown_settings then []
    else begin
      reported_unknown_settings := unknown;
      let params = ShowMessageParams.{ type_ = MessageType.Warning; message } in
      let notification = Lsp.Server_notification.(to_jsonrpc (ShowMessage params)) in
      [Sel.now @@ LspManagerEvent (Send (Notification notification))]
    end

let configure json =
  Result.map (fun settings ->
    do_configuration settings;
    settings, warn_on_unknown_settings json settings) (decode_settings json)

let do_initialize params =
  let Lsp.Types.InitializeParams.{ initializationOptions } = params in
  let configured =
    match initializationOptions with
    | None -> log.info (fun () -> "client sent no initialization options, using default settings"); Ok []
    | Some initializationOptions -> Result.map snd (configure initializationOptions)
  in
  match configured with
  | Error msg ->
    let message = "Invalid initialization options: " ^ msg in
    log.error (fun () -> message);
    Error { code = Some Jsonrpc.Response.Error.Code.InvalidParams; message }, []
  | Ok warnings ->
  let textDocumentSync = `TextDocumentSyncKind TextDocumentSyncKind.Incremental in
  let completionProvider = CompletionOptions.create ~resolveProvider:false () in
  let documentSymbolProvider = `DocumentSymbolOptions (DocumentSymbolOptions.create ~workDoneProgress:true ()) in
  let documentHighlightProvider = `Bool true in
  let hoverProvider = `Bool true in
  let definitionProvider = `Bool Dm.DocumentManager.definition_supported in
  let foldingRangeProvider = `Bool true in
  let selectionRangeProvider = `Bool true in
  let experimental = `Assoc [
    "rocq", `Assoc [
      "version", `String Coq_config.version;
      "ocamlVersion", `String Coq_config.caml_version;
    ]
  ] in
  let capabilities = ServerCapabilities.create
    ~textDocumentSync
    ~completionProvider
    ~hoverProvider
    ~definitionProvider
    ~documentSymbolProvider
    ~documentHighlightProvider
    ~foldingRangeProvider
    ~selectionRangeProvider
    ~experimental
  ()
  in
  let initialize_result = Lsp.Types.InitializeResult.{
    capabilities = capabilities;
    serverInfo = Some server_info;
  } in
  log.info (fun () -> "---------------- initialized --------------");
  let debug_events = Dm.Log.lsp_initialization_done () |> inject_debug_events in
  Ok initialize_result, debug_events@warnings@[Sel.now @@ LspManagerEvent (send_configuration_request ())]

let do_shutdown () = Ok(()), []

let do_exit () =
  exit 0

let publish_diagnostics uri doc =
  let diagnostics = Dm.DocumentManager.all_diagnostics doc in
  let diagnostics =
    if !full_diagnostics then diagnostics
    else List.filter (fun d -> d.Diagnostic.severity <> Some DiagnosticSeverity.Information) diagnostics
  in
  let params = Lsp.Types.PublishDiagnosticsParams.create ~diagnostics ~uri () in
  let diag_notification = Lsp.Server_notification.PublishDiagnostics params in
  output_notification (Std diag_notification)

let send_highlights uri doc =
  let { Dm.Types.processing;  processed; prepared } =
    Dm.DocumentManager.executed_ranges doc in
  let notification = Notification.Server.UpdateHighlights {
    uri;
    preparedRange = prepared;
    processingRange = processing;
    processedRange = processed;
  }
  in
  output_json @@ Jsonrpc.Notification.yojson_of_t @@ Notification.Server.to_jsonrpc notification

let send_rocq_debug message =
  let notification = Notification.Server.RocqLogMessage {message} in
  output_notification notification

let send_error_notification message =
  let type_ = MessageType.Error in
  let params = ShowMessageParams.{type_; message} in
  let notification = Lsp.Server_notification.ShowMessage params in
  output_json @@ Jsonrpc.Notification.yojson_of_t @@ Lsp.Server_notification.to_jsonrpc notification

let update_view ?(update=Dm.Types.full_view_update) uri st =
  if (Dm.ExecutionManager.is_diagnostics_enabled ()) then (
    if update.highlights then send_highlights uri st;
    if update.diagnostics then publish_diagnostics uri st;
  )

let replace_state path st visible = Hashtbl.replace states path { st; visible}

(* Every handler that acts on a document starts by looking it up in [states].
   When the document is unknown the event is logged and dropped; what "dropped"
   means depends on the handler's return shape, hence the variants below. *)
let with_document_or ~default handler uri f =
  match Hashtbl.find_opt states (DocumentUri.to_path uri) with
  | None -> log.debug (fun () -> "[" ^ handler ^ "] ignoring event on non existent document"); default
  | Some tab -> f tab

let document_does_not_exist = Error { message = "Document does not exist"; code = None }

(* For notification handlers: no events on an unknown document. *)
let with_document handler uri f = with_document_or ~default:[] handler uri f

(* For request handlers replying with a result and events. *)
let with_document_request handler uri f = with_document_or ~default:(document_does_not_exist, []) handler uri f

let log_notification method_ = log.debug (fun () -> "Received notification: " ^ method_)

let run_documents () =
  let interpret_doc_in_bg path { st : Dm.DocumentManager.state ; visible } events =
      let st = Dm.DocumentManager.reset_to_top st in
      let (st, events') = Dm.DocumentManager.interpret_in_background st in
      let uri = DocumentUri.of_path path in
      replace_state path st visible;
      update_view uri st;
      let events' = inject_dm_events (uri, events') in
      events@events'
  in
  Hashtbl.fold interpret_doc_in_bg states []

let reset_observe_ids () =
  let reset_doc_observe_id path {st : Dm.DocumentManager.state; visible} =
    let st = Dm.DocumentManager.reset_to_top st in
    let uri = DocumentUri.of_path path in
    replace_state path st visible;
    update_view uri st
  in
  Hashtbl.iter reset_doc_observe_id states

[%%if rocq = "8.18" || rocq = "8.19" || rocq = "8.20"]
(* in these rocq versions init_runtime called globally for the process includes init_document
   this means in these versions we do not support local _CoqProject except for the effect on injections
   (eg -noinit) *)
let init_document _ vst = vst
[%%else]
let init_document local_args vst =
  let () = Vernacstate.unfreeze_full_state vst in
  let () = Coqinit.init_document local_args in
  Vernacstate.freeze_full_state ()
[%%endif]

let open_new_document uri text =
  let vst = get_init_state () in
  let local_args = Args.get_local_args (Args.Document (DocumentUri.to_path uri)) in
  let vst = init_document local_args vst in
  let st, events = try Dm.DocumentManager.init vst ~opts:(Coqargs.injection_commands local_args) uri ~text with
    e -> raise e
  in
  Hashtbl.add states (DocumentUri.to_path uri) { st ; visible = true; };
  update_view uri st;
  inject_dm_events (uri, events)

let textDocumentDidOpen params =
  let Lsp.Types.DidOpenTextDocumentParams.{ textDocument = { uri; text } } = params in
  let path = DocumentUri.to_path uri in
  match Hashtbl.find_opt states path with
  | None -> open_new_document uri text
  | Some { st } ->
    let raw_document = Dm.DocumentManager.Internal.raw_document st in
    let current_text = Dm.RawDocument.text raw_document in
    let st, events =
      if current_text = text then st, []
      else
        let start = Position.create ~line:0 ~character:0 in
        let end_ = Dm.RawDocument.position_of_loc raw_document (String.length current_text) in
        Dm.DocumentManager.apply_text_edits st [(Range.create ~start ~end_, text)]
    in
    replace_state path st true;
    update_view uri st;
    inject_dm_events (uri, events)

(* lsp 1.28 split TextDocumentContentChangeEvent into a partial change (with
   a range) and a whole document change (without), we only handle the former *)
[%%if lsp < (1, 28, 0)]
let mk_text_edit TextDocumentContentChangeEvent.{ range; text } =
  Option.get range, text
[%%else]
let mk_text_edit = function
  | `TextDocumentContentChangePartial TextDocumentContentChangePartial.{ range; text } ->
    range, text
  | `TextDocumentContentChangeWholeDocument _ -> invalid_arg "option is None"
[%%endif]

let textDocumentDidChange params =
  let Lsp.Types.DidChangeTextDocumentParams.{ textDocument; contentChanges } = params in
  let uri = textDocument.uri in
  let@ { st; visible } = with_document "textDocumentDidChange" uri in
  let text_edits = List.map mk_text_edit contentChanges in
  let st, events = Dm.DocumentManager.apply_text_edits st text_edits in
  replace_state (DocumentUri.to_path uri) st visible;
  update_view uri st;
  inject_dm_events (uri, events)

let current_memory_usage () =
  let { Gc.heap_words; _ } = Gc.stat () in
  Sys.word_size / 8 * heap_words

let purge_invisible_tabs () =
  Hashtbl.filter_map_inplace (fun u ({ st; visible } as v) ->
    if visible || Dm.DocumentManager.has_deferred_requests st then Some v
    else begin
      log.info (fun () -> Printf.sprintf "memory above limit, dropping the state of closed document %s (it rechecks on reopen)" u);
      None
    end)
  states

let consider_purge_invisible_tabs () =
  let usage = current_memory_usage () in
  if usage > !max_memory_usage (* 4G *) then begin
    purge_invisible_tabs ();
    let vst = get_init_state () in
    Vernacstate.unfreeze_full_state vst;
    Vernacstate.Interp.invalidate_cache ();
    Gc.compact ();
    let new_usage = current_memory_usage () in
    log.info (fun () -> Printf.sprintf "memory footprint %d -> %d (limit %d)" usage new_usage !max_memory_usage);
  end

let textDocumentDidClose params =
  let Lsp.Types.DidCloseTextDocumentParams.{ textDocument } = params in
  let path = DocumentUri.to_path textDocument.uri in
  with_document_or ~default:() "textDocumentDidClose" textDocument.uri (fun { st } ->
    let st = cancel_deferred_requests (fun _ -> true) st in
    replace_state path st false);
  consider_purge_invisible_tabs ();
  [] (* TODO handle properly *)

let textDocumentHover params =
  let Lsp.Types.HoverParams.{ textDocument; position } = params in
  let@ { st } = with_document_request "textDocumentHover" textDocument.uri in
  match Dm.DocumentManager.hover st position with
  | Some contents -> Ok (Some (Hover.create ~contents:(`MarkupContent contents) ())), []
  | None -> Ok None, []

let textDocumentHighlight params =
  let Lsp.Types.DocumentHighlightParams.{ textDocument; position } = params in
  let@ { st } = with_document_request "textDocumentHighlight" textDocument.uri in
  let ranges = Dm.DocumentManager.highlight st position in
  Ok (Some (List.map (fun range -> DocumentHighlight.create ~range:range ()) ranges)), []

let textDocumentDefinition params =
  let Lsp.Types.DefinitionParams.{ textDocument; position } = params in
  let@ { st } = with_document_request "textDocumentDefinition" textDocument.uri in
  match Dm.DocumentManager.jump_to_definition st position with
  | None -> log.debug (fun () -> "[textDocumentDefinition] could not find symbol location"); Ok None, []
  | Some (range, uri) ->
    let uri = DocumentUri.of_path uri in
    let location = Location.create ~range:range ~uri:uri in
    Ok (Some (`Location [location])), []

let rocqtopInterpretToPoint params =
  let Notification.Client.InterpretToPointParams.{ textDocument; position } = params in
  let uri = textDocument.uri in
  let@ _ = with_document_request "interpretToPoint" uri in
  let events = Dm.DocumentManager.interpret_to_position position in
  Ok (), inject_dm_events (uri, events)

let rocqtopStepBackward params =
  let Notification.Client.StepBackwardParams.{ textDocument = { uri } } = params in
  let@ _ = with_document_request "stepBackward" uri in
  let events = Dm.DocumentManager.interpret_to_previous () in
  Ok (), inject_dm_events (uri,events)

let rocqtopStepForward params =
  let Notification.Client.StepForwardParams.{ textDocument = { uri } } = params in
  let@ _ = with_document_request "stepForward" uri in
  let events = Dm.DocumentManager.interpret_to_next () in
  Ok (), inject_dm_events (uri,events)

  let make_CompletionItem line_range i item : CompletionItem.t =
    match item with
    | Dm.CompletionItems.Library item ->
      let (label, insertText, typ, path, debug_info) = Dm.CompletionItems.pp_completion_item_lib item in
      CompletionItem.create
        ~label
        ~labelDetails:(CompletionItemLabelDetails.create ~detail:(" " ^ typ) ~description:path ())
        ~insertText
        ~documentation:(`String debug_info)
        ~sortText:(Printf.sprintf "%5d" i)
        ?filterText:(if label == insertText then None else Some (insertText))
        ()
    | Dm.CompletionItems.Builtin item ->
      let detail, kind = match item.kind with
        | Dm.CompletionItems.Command -> "Command", CompletionItemKind.Method
        | Dm.CompletionItems.Flag -> "Flag", CompletionItemKind.Constant
        | Dm.CompletionItems.Option -> "Option", CompletionItemKind.Property
        | Dm.CompletionItems.Table -> "Table", CompletionItemKind.Field
        | Dm.CompletionItems.Attribute -> "Attribute", CompletionItemKind.Enum
      in
      let documentation = `MarkupContent (MarkupContent.create
        ~kind:MarkupKind.Markdown
        ~value:(Printf.sprintf "%s\n\n[See full docs](%s)" item.raw.documentation item.documentation_url)) in
      let insertText, textEdit =
        match item.kind with
        | Dm.CompletionItems.Attribute -> (Some item.snippet, None)
        | Dm.CompletionItems.Command
        | Dm.CompletionItems.Flag
        | Dm.CompletionItems.Option
        | Dm.CompletionItems.Table ->
          let edit = `TextEdit (TextEdit.create ~newText:item.snippet ~range:line_range) in
          (None, Some edit)
      in
      CompletionItem.create
        ~label:item.label
        ?textEdit
        ?insertText
        ~detail ~kind ~documentation
        ~insertTextFormat:InsertTextFormat.Snippet
        ()

let textDocumentCompletion params =
  let return_completion ~isIncomplete ~items =
    Ok (Some (`CompletionList (Lsp.Types.CompletionList.create ~isIncomplete ~items ())))
  in
  let Lsp.Types.CompletionParams.{ textDocument = { uri }; position } = params in
  let@ { st } = with_document_request "textDocumentCompletion" uri in
  (* for some completions, we want to replace more than just the current word *)
  let line_range = Dm.DocumentManager.get_current_line_range st position in
  let items = List.mapi (make_CompletionItem line_range) (Dm.DocumentManager.get_completions st position) in
  (* if we have no completions, we mark the list as incomplete to let the client query us again *)
  return_completion ~isIncomplete:(List.length items = 0) ~items, []

let documentFoldingRange params =
  let Lsp.Types.FoldingRangeParams.{ textDocument = { uri } } = params in
  let@ { st } = with_document_or ~default:document_does_not_exist "documentFoldingRange" uri in
  log.debug (fun () -> "[documentFoldingRange] getting folding ranges");
  let folding_ranges = Dm.DocumentManager.get_folding_ranges st in
  Ok(Some folding_ranges)

(* lsp 1.28 made the result of SelectionRange optional *)
[%%if lsp < (1, 28, 0)]
let selection_ranges l = l
[%%else]
let selection_ranges l = Some l
[%%endif]

let documentSelectionRanges params =
  let Lsp.Types.SelectionRangeParams.{ textDocument = { uri }; positions } = params in
  match Hashtbl.find_opt states (DocumentUri.to_path uri) with
  | None -> log.debug (fun () -> "[documentSelectionRanges] ignoring event on non existent document"); Ok (selection_ranges [])
  | Some { st } ->
    log.debug (fun () -> "[documentSelectionRanges] getting selection ranges");
    Ok (selection_ranges (List.map (fun pos -> Dm.DocumentManager.get_selection_range st pos) positions))

let documentSymbol params =
  let Lsp.Types.DocumentSymbolParams.{ textDocument = {uri} } = params in
  let@ { st } = with_document_request "documentSymbol" uri in
  log.debug (fun () -> "[documentSymbol] getting symbols");
  let symbols = Dm.DocumentManager.get_document_symbols st in
  Ok(Some (`DocumentSymbol symbols)), []

let rocqtopResetRocq params =
  let Request.Client.ResetParams.{ textDocument = { uri } } = params in
  let@ { st; visible } = with_document_request "resetRocq" uri in
  let st, events = Dm.DocumentManager.reset st in
  replace_state (DocumentUri.to_path uri) st visible;
  update_view uri st;
  Ok(()), (uri,events) |> inject_dm_events

let rocqtopInterpretToEnd params =
  let Notification.Client.InterpretToEndParams.{ textDocument = { uri } } = params in
  let@ _ = with_document_request "interpretToEnd" uri in
  let events = Dm.DocumentManager.interpret_to_end () in
  Ok (), inject_dm_events (uri,events)

let rocqtopLocate params =
  let Request.Client.LocateParams.{ textDocument = { uri }; position; pattern } = params in
  let@ { st } = with_document_request "locate" uri in
  Dm.DocumentManager.locate st position ~pattern, []

let rocqtopPrint params =
  let Request.Client.PrintParams.{ textDocument = { uri }; position; pattern } = params in
  let@ { st } = with_document_request "print" uri in
  Dm.DocumentManager.print st position ~pattern, []

let rocqtopAbout params =
  let Request.Client.AboutParams.{ textDocument = { uri }; position; pattern } = params in
  let@ { st } = with_document_request "about" uri in
  Dm.DocumentManager.about st position ~pattern, []

let rocqtopCheck params =
  let Request.Client.CheckParams.{ textDocument = { uri }; position; pattern } = params in
  let@ { st } = with_document_request "check" uri in
  Dm.DocumentManager.check st position ~pattern, []

let rocqtopSearch params =
  let Request.Client.SearchParams.{ textDocument = { uri }; id; position; pattern } = params in
  let@ { st } = with_document_request "search" uri in
  try
    let notifications = Dm.DocumentManager.search st ~id position pattern in
    Ok(()), inject_notifications notifications
  with e ->
    let e, info = Exninfo.capture e in
    let message = Pp.string_of_ppcmds @@ CErrors.iprint (e, info) in
    Error({message; code=None}), []

let sendDocumentState params =
  let Request.Client.DocumentStateParams.{ textDocument } = params in
  let uri = textDocument.uri in
  let@ { st } = with_document_request "documentState" uri in
  let document = Dm.DocumentManager.Internal.string_of_state st in
  Ok Request.Client.DocumentStateResult.{ document }, []

let sendDocumentProofs params =
  let Request.Client.DocumentProofsParams.{ textDocument } = params in
  let uri = textDocument.uri in
  let@ { st } = with_document_request "documentProofs" uri in
  if Dm.DocumentManager.is_parsing st then
    Error {code=(Some Jsonrpc.Response.Error.Code.ServerCancelled); message="Parsing not finished"} , []
  else
    let proofs = Dm.DocumentManager.get_document_proofs st in
    Ok Request.Client.DocumentProofsResult.{ proofs }, []

let rocqtopPrintingOptions params =
  let Request.Client.PrintingOptionsParams.{ textDocument = { uri }; position } = params in
  let@ { st } = with_document_request "printingOptions" uri in
  let options = Dm.DocumentManager.printing_options st position in
  Ok Request.Client.PrintingOptionsResult.{ options }, []

let rocqtopSetPrintingOption params =
  let Request.Client.SetPrintingOptionParams.{ textDocument = { uri }; name; value } = params in
  let@ { st; visible } = with_document_request "setPrintingOption" uri in
  match Dm.DocumentManager.set_printing_option st name value with
  | Error message -> Error { message; code = None }, []
  | Ok st ->
    replace_state (DocumentUri.to_path uri) st visible;
    Ok (), inject_dm_events (uri, Dm.DocumentManager.refresh_proof_view st)

let rocqtopResetPrintingOptions params =
  let Request.Client.ResetPrintingOptionsParams.{ textDocument = { uri } } = params in
  let@ { st; visible } = with_document_request "resetPrintingOptions" uri in
  let st = Dm.DocumentManager.reset_printing_options st in
  replace_state (DocumentUri.to_path uri) st visible;
  Ok (), inject_dm_events (uri, Dm.DocumentManager.refresh_proof_view st)

let workspaceDidChangeConfiguration params =
  let Lsp.Types.DidChangeConfigurationParams.{ settings } = params in
  match configure settings with
  | Error msg ->
    let message = "Invalid configuration, keeping the previous one: " ^ msg in
    log.error (fun () -> message);
    send_error_notification message;
    []
  | Ok (settings, warnings) ->
    warnings @
    match settings.proof.mode with
    | Continuous -> run_documents ()
    | Manual -> reset_observe_ids (); ([] : events)

let is_interpretation_request Jsonrpc.Request.{ method_; _ } =
  List.mem method_
    [ "prover/interpretToPoint"; "prover/interpretToEnd"; "prover/stepForward"; "prover/stepBackward" ]

let handle_interrupt params =
  let Notification.Client.InterruptParams.{ textDocument } = params in
  let uri = textDocument.uri in
  let@ { st; visible } = with_document_request "interrupt" uri in
  Dm.DocumentManager.interrupt_execution st;
  (* A request that waits for parsing would otherwise start after the interrupt. *)
  let st = cancel_deferred_requests is_interpretation_request st in
  replace_state (DocumentUri.to_path uri) st visible;
  Ok (), []

let dispatch_std_request : type a. a Lsp.Client_request.t -> (a, error) result * events = function
  | Initialize params -> do_initialize params
  | Shutdown -> do_shutdown ()
  | TextDocumentCompletion params -> textDocumentCompletion params
  | TextDocumentDefinition params -> textDocumentDefinition params
  | TextDocumentHover params -> textDocumentHover params
  | TextDocumentHighlight params -> textDocumentHighlight params
  | DocumentSymbol params -> documentSymbol params
  | TextDocumentFoldingRange params -> documentFoldingRange params, []
  | SelectionRange params -> documentSelectionRanges params, []
  | UnknownRequest _ | _  -> Error ({message="Received unknown request"; code=None}), []

let dispatch_request : type a. a Request.Client.t -> (a,error) result * events = function
  | Std req -> dispatch_std_request req
  | Reset params -> rocqtopResetRocq params
  | About params -> rocqtopAbout params
  | Check params -> rocqtopCheck params
  | Locate params -> rocqtopLocate params
  | Print params -> rocqtopPrint params
  | Search params -> rocqtopSearch params
  | DocumentState params -> sendDocumentState params
  | DocumentProofs params -> sendDocumentProofs params
  | PrintingOptions params -> rocqtopPrintingOptions params
  | SetPrintingOption params -> rocqtopSetPrintingOption params
  | ResetPrintingOptions params -> rocqtopResetPrintingOptions params
  | InterpretToPoint params -> rocqtopInterpretToPoint params
  | InterpretToEnd params -> rocqtopInterpretToEnd params
  | StepForward params -> rocqtopStepForward params
  | StepBackward params -> rocqtopStepBackward params
  | Interrupt params -> handle_interrupt params

let deferred_request_target : type a. a Request.Client.t -> string option =
  fun request ->
  let open Request.Client in
  match request with
  | Std (Lsp.Client_request.DocumentSymbol params) ->
    let Lsp.Types.DocumentSymbolParams.{ textDocument = { uri }; _ } = params in
    Some (DocumentUri.to_path uri)
  | Std (Lsp.Client_request.TextDocumentFoldingRange params) ->
    let Lsp.Types.FoldingRangeParams.{ textDocument = { uri }; _ } = params in
    Some (DocumentUri.to_path uri)
  | DocumentState params ->
    let ExtProtocol.Request.Client.DocumentStateParams.{ textDocument = { uri }; _ } = params in
    Some (DocumentUri.to_path uri)
  | InterpretToPoint { textDocument = { uri }; _ }
  | InterpretToEnd { textDocument = { uri } }
  | StepForward { textDocument = { uri } }
  | StepBackward { textDocument = { uri } } ->
    Some (DocumentUri.to_path uri)
  | _ -> None

let defer_request request path st visible =
  let st = Dm.DocumentManager.defer_request request st in
  ensure_parsed_event path st visible

let output_success : type a. Jsonrpc.Request.t -> a Request.Client.t -> a -> unit =
  fun request typed_request response ->
  let response = Request.Client.yojson_of_result typed_request response in
  output_json @@ Jsonrpc.Response.(yojson_of_t @@ ok request.id response)

let set_request_id : type a. Jsonrpc.Id.t -> a Request.Client.t -> events -> events =
  fun id request events ->
  match request with
  | Reset _ -> events
  | _ ->
    List.map (Sel.Event.map (function
      | DocumentManagerEvent e -> DocumentManagerEvent { e with request_id = Some id }
      | event -> event)) events

let dispatch_decoded_and_respond : type a. Jsonrpc.Request.t -> a Request.Client.t -> events =
  fun request typed_request ->
  (* Never leave a request unanswered: the client would wait forever *)
  let response, events =
    try dispatch_request typed_request
    with
    | Ppx_yojson_conv_lib.Yojson_conv.Of_yojson_error (exn, json) ->
      let message = "Invalid parameters: " ^ string_of_decoding_error exn json in
      Error { code = Some Jsonrpc.Response.Error.Code.InvalidParams; message }, []
    | exn when CErrors.noncritical exn ->
      let message = "Internal error: " ^ Printexc.to_string exn in
      log.error (fun () -> Printf.sprintf "%s (request %s)" message request.method_);
      Error { code = Some Jsonrpc.Response.Error.Code.InternalError; message }, []
  in
  begin match response with
  | Error {code; message} ->
    let code = Option.default Jsonrpc.Response.Error.Code.RequestFailed code in
    output_json @@ Jsonrpc.Response.(yojson_of_t @@ error request.id (Error.make ~code ~message ()))
  | Ok response -> output_success request typed_request response
  end;
  set_request_id request.id typed_request events

let output_invalid_params request_id reason =
  let message = Printf.sprintf "Invalid parameters: %s" reason in
  let code = Jsonrpc.Response.Error.Code.InvalidParams in
  output_json @@ Jsonrpc.Response.(yojson_of_t @@ error request_id (Error.make ~code ~message ()))

let dispatch_and_respond request =
  match Request.Client.t_of_jsonrpc request with
  | Error e -> output_invalid_params request.id e; []
  | Ok (Pack typed_request) -> dispatch_decoded_and_respond request typed_request

let handle_lsp_request request =
  match Request.Client.t_of_jsonrpc request with
  | Error e -> output_invalid_params request.id e; []
  | Ok (Pack typed_request) ->
    begin match deferred_request_target typed_request with
    | Some path ->
      begin match Hashtbl.find_opt states path with
      | Some { st; visible } when Dm.DocumentManager.is_parsing st ->
        log.debug (fun () -> "deferring request while parsing: " ^ request.method_);
        defer_request request path st visible
      | _ -> dispatch_decoded_and_respond request typed_request
      end
    | None -> dispatch_decoded_and_respond request typed_request
    end

let resume_deferred_requests path =
  match Hashtbl.find_opt states path with
  | None -> []
  | Some { st; visible } ->
    if not (Dm.DocumentManager.has_deferred_requests st) then []
    else if Dm.DocumentManager.is_parsing st then ensure_parsed_event path st visible
    else
      let requests, st = Dm.DocumentManager.take_deferred_requests (fun _ -> true) st in
      replace_state path st visible;
      List.concat_map dispatch_and_respond requests

(* lsp 1.28 gave the Initialized notification its (empty) parameters *)
[%%if lsp < (1, 28, 0)]
let is_initialized = function Lsp.Client_notification.Initialized -> true | _ -> false
[%%else]
let is_initialized = function Lsp.Client_notification.Initialized _ -> true | _ -> false
[%%endif]

let dispatch_std_notification =
  let open Lsp.Client_notification in function
  | TextDocumentDidOpen params -> log_notification "textDocument/didOpen";
    begin try textDocumentDidOpen params with
      exn -> let info = Exninfo.capture exn in
      let message = "Error while opening document. " ^ Pp.string_of_ppcmds @@ CErrors.iprint_no_report info in
      send_error_notification message; []
    end
  | TextDocumentDidChange params -> log_notification "textDocument/didChange";
    textDocumentDidChange params
  | TextDocumentDidClose params -> log_notification "textDocument/didClose";
    textDocumentDidClose params
  | ChangeConfiguration params -> log_notification "workspace/didChangeConfiguration";
    workspaceDidChangeConfiguration params
  | CancelRequest id ->
    cancel_deferred_request id;
    []
  | n when is_initialized n -> []
  | Exit ->
    do_exit ()
  | UnknownNotification _ | _ -> log.debug (fun () -> "Received unknown notification"); []

let dispatch_notification =
  let open Notification.Client in function
  (* Deprecated: these notifications run the handlers of the requests with the
     same names, and drop the result. *)
  | InterpretToPoint params -> log_notification "prover/interpretToPoint"; snd (rocqtopInterpretToPoint params)
  | InterpretToEnd params -> log_notification "prover/interpretToEnd"; snd (rocqtopInterpretToEnd params)
  | StepBackward params -> log_notification "prover/stepBackward"; snd (rocqtopStepBackward params)
  | StepForward params -> log_notification "prover/stepForward"; snd (rocqtopStepForward params)
  | Interrupt params -> log_notification "prover/interrupt"; snd (handle_interrupt params)
  | Std notif -> dispatch_std_notification notif

let handle_lsp_event = function
  | Receive None -> [lsp]
  | Receive (Some rpc) ->
    lsp :: (* the event is recurrent *)
    begin try
      let json = Jsonrpc.Packet.yojson_of_t rpc in
      log.debug (fun () -> "received: " ^ Yojson.Safe.pretty_to_string ~std:true json);
      begin match rpc with
      | Request req ->
          log.debug (fun () -> "ui request: " ^ req.method_);
          handle_lsp_request req
      | Notification notif ->
        begin match Notification.Client.of_jsonrpc notif with
        | Ok notif -> dispatch_notification notif
        | Error e -> log.error (fun () -> Printf.sprintf "cannot decode notification %s, ignoring it: %s" notif.method_ e); []
        end
      | Response { id; _ } ->
          log.debug (fun () -> "ignoring unknown response to request " ^ Yojson.Safe.to_string (Jsonrpc.Id.yojson_of_t id));
          []
      | Batch_response _ -> log.debug (fun () -> "Unsupported batch response received"); []
      | Batch_call _ -> log.debug (fun () -> "Unsupported batch call received"); []
      end
    with Ppx_yojson_conv_lib__Yojson_conv.Of_yojson_error(exn, json) ->
      log.error (fun () -> Printf.sprintf "cannot decode message, ignoring it: %s in %s" (Printexc.to_string exn) (Yojson.Safe.to_string json));
      []
    end
  | Send jsonrpc ->
    output_json (Jsonrpc.Packet.yojson_of_t jsonrpc); []

let pr_lsp_event fmt = function
  | Receive _ -> Format.fprintf fmt "Request"
  | Send _ -> Format.fprintf fmt "Send"

let handle_event = function
  | LspManagerEvent e -> handle_lsp_event e
  | DocumentManagerEvent { uri; request_id; event } ->
    let@ { st; visible } = with_document "handle_event" uri in
    let handled_event = Dm.DocumentManager.handle_event event st in
    let events = handled_event.events in
    begin match handled_event.state with
      | None -> ()
      | Some (st, update) ->
        replace_state (DocumentUri.to_path uri) st visible;
        update_view ~update uri st
    end;
    Option.iter (output_notification ?request_id) handled_event.notification;
    inject_dm_events ?request_id (uri, events)
  | ResumeDeferredRequests path ->
    resume_deferred_requests path
  | Notification notification ->
    begin match notification with
    | QueryResultNotification params ->
      output_notification @@ SearchResult params; [inject_notification Dm.SearchQuery.query_feedback]
    end
  | LogEvent e ->
    send_rocq_debug e; [inject_debug_event Dm.Log.debug]

let pr_event fmt = function
  | LspManagerEvent e -> pr_lsp_event fmt e
  | DocumentManagerEvent { event } ->
    Format.fprintf fmt "%a" Dm.DocumentManager.pp_event event
  | ResumeDeferredRequests path ->
    Format.fprintf fmt "ResumeDeferredRequests %s" path
  | Notification _ -> Format.fprintf fmt "notif"
  | LogEvent _ -> Format.fprintf fmt "debug"

let init () =
  init_state := Some (Vernacstate.freeze_full_state ());
  [lsp]
