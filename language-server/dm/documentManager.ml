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

[%%import "vsrocq_config.mlh"]

open Lsp.Types
open Protocol.LspWrapper
open Protocol.Printing
open Types

let log = Log.mk_log "documentManager"

type blocking_error = {
  last_range: Range.t;
  error_range: Range.t
}

type document_state =
| Parsing
| Parsed
(* | Executing of sentence_id TODO: ADD EXEDCUTING STATE
| Executed of sentence_id *)

type state = {
  uri : DocumentUri.t;
  init_vs : Vernacstate.t;
  opts : Coqargs.injection_command list;
  refresh_initial_state : (unit -> Vernacstate.t) option;
  document : Document.document;
  document_state: document_state;
  folding_entries_cache : DocumentEntries.entries option ref;
  feedback_pipe : feedback_pipe;
  pending_feedback : feedback_data list;
  checking_state : CheckingManager.state;
  parsed_resolver : unit Sel.Promise.handler option;
  deferred_requests : Jsonrpc.Request.t list;
  printing : Protocol.PrintingOptions.t; (* the Printing flags set by the user *)
}
type event =
  | ParseBegin
  | DocumentEvent of Document.event
  | InteractionManagerEvent of CheckingManager.event
  | LocalFeedback of feedback_data list

let pp_event fmt = function
  | ParseBegin -> Stdlib.Format.fprintf fmt "ParseBegin"
  | DocumentEvent event -> Stdlib.Format.fprintf fmt "DocumentEvent event: "; Document.pp_event fmt event
  | InteractionManagerEvent event -> Stdlib.Format.fprintf fmt "InteractionManagerEvent event: "; CheckingManager.pp_event fmt event
  | LocalFeedback _ -> Stdlib.Format.fprintf fmt "LocalFeedback"

let inject_im_event x = Sel.Event.map (fun e -> InteractionManagerEvent e) x
let inject_im_events events = List.map inject_im_event events

let inject_doc_event x = Sel.Event.map (fun e -> DocumentEvent e) x
let inject_doc_events events = List.map inject_doc_event events

let mk_parsing_begin_event () =
  Sel.now ~undup:(=) ~priority:PriorityManager.launch_parsing ParseBegin

type events = event Sel.Event.t list

let is_parsing st =  st.document_state = Parsing

(** Queue a request until this document has been parsed. *)
let defer_request request st =
  { st with deferred_requests = st.deferred_requests @ [request] }

(** Remove and return the deferred requests matching the predicate. *)
let take_deferred_requests pred st =
  let selected, deferred_requests = List.partition pred st.deferred_requests in
  selected, { st with deferred_requests }

(** Check whether this document has requests waiting for parsing. *)
let has_deferred_requests st = st.deferred_requests <> []

(** Fulfill the registered parse event and remove its resolver from the state. *)
let signal_parsed st =
  Option.iter (fun resolver -> Sel.Promise.fulfill resolver ()) st.parsed_resolver;
  { st with parsed_resolver = None }

(** Register at most one event for the current parsing period. *)
let await_parsed_event st =
  match st.document_state, st.parsed_resolver with
  | Parsed, _ -> st, Some (Sel.now ())
  | Parsing, Some _ -> st, None
  | Parsing, None ->
    let promise, resolver = Sel.Promise.make () in
    let st = { st with parsed_resolver = Some resolver } in
    st, Some (Sel.On.promise ~priority:PriorityManager.parsing
      ~name:"document parsed" promise (function
      | Sel.Promise.Fulfilled () -> ()
      | Sel.Promise.Rejected exn -> raise exn))

let release_parsed_event = signal_parsed

[%%if lsp < (1,19,0) ]
let message_of_string x = x
[%%else]
let message_of_string x = `String x
[%%endif]

let make_diagnostic doc range oloc message severity code =
  let range =
    match oloc with
    | None -> range
    | Some loc ->
      RawDocument.range_of_loc (Document.raw_document doc) loc
  in
  let code, data =
    match code with
    | None -> None, None
    | Some (x,z) -> Some x, Some z in
  Diagnostic.create ?code ?data ~range ~message:(message_of_string message) ~severity ()

let mk_diag st (id,(lvl,oloc,qf,msg)) =
  let code =
    match qf with
    | [] -> None
    | qf ->
      let code : Jsonrpc.Id.t * Lsp.Import.Json.t =
        let open Lsp.Import.Json in
        (`String "quickfix-replace",
        qf |> yojson_of_list
        (fun qf ->
            let s = Pp.string_of_ppcmds @@ Quickfix.pp qf in
            let loc = Quickfix.loc qf in
            let range = RawDocument.range_of_loc (Document.raw_document st.document) loc in
            QuickFixData.yojson_of_t (QuickFixData.{range; text = s})
        ))
        in
      Some code
    in
    let lvl = DiagnosticSeverity.of_feedback_level lvl in
    make_diagnostic st.document (Document.range_of_id st.document id) oloc (Pp.string_of_ppcmds msg) lvl code

let mk_error_diag st (id,(oloc,msg,qf)) = (* mk_diag st (id,(Feedback.Error,oloc, msg)) *)
  let code =
    match qf with
    | None -> None
    | Some qf ->
      let code : Jsonrpc.Id.t * Lsp.Import.Json.t =
        let open Lsp.Import.Json in
        (`String "quickfix-replace",
        qf |> yojson_of_list
        (fun qf ->
            let s = Pp.string_of_ppcmds @@ Quickfix.pp qf in
            let loc = Quickfix.loc qf in
            let range = RawDocument.range_of_loc (Document.raw_document st.document) loc in
            QuickFixData.yojson_of_t (QuickFixData.{range; text = s})
        ))
        in
      Some code
  in
  let lvl = DiagnosticSeverity.of_feedback_level Feedback.Error in
  make_diagnostic st.document (Document.range_of_id st.document id) oloc (Pp.string_of_ppcmds msg) lvl code


let mk_parsing_error_diag st Document.{ msg = (oloc,msg); start; stop; qf } =
  let doc = Document.raw_document st.document in
  let severity = DiagnosticSeverity.Error in
  let start = RawDocument.position_of_loc doc start in
  let end_ = RawDocument.position_of_loc doc stop in
  let range = Range.{ start; end_ } in
  let code =
    match qf with
    | None -> None
    | Some qf ->
      let code : Jsonrpc.Id.t * Lsp.Import.Json.t =
        let open Lsp.Import.Json in
        (`String "quickfix-replace",
         qf |> yojson_of_list
         (fun qf ->
            let s = Pp.string_of_ppcmds @@ Quickfix.pp qf in
            let loc = Quickfix.loc qf in
            let range = RawDocument.range_of_loc (Document.raw_document st.document) loc in
            QuickFixData.yojson_of_t (QuickFixData.{range; text = s})
        ))
        in
      Some code
  in
  make_diagnostic st.document range oloc (Pp.string_of_ppcmds msg) severity code

let all_diagnostics st =
  let parse_errors = Document.parse_errors st.document in
  let all_exec_errors = Document.all_checking_errors st.document in
  let all_feedback = Document.all_feedback st.document in
  (* we are resilient to a state where invalidate was not called yet *)
  let exists (id,_) = Option.has_some (Document.get_sentence st.document id) in
  let not_info (_, (lvl, _, _, _)) =
    match lvl with
    | Feedback.Info -> false
    | _ -> true
  in
  let exec_errors = all_exec_errors |> List.filter exists in
  let feedback = all_feedback |> List.filter not_info in
  List.map (mk_parsing_error_diag st) parse_errors @
    List.map (mk_error_diag st) exec_errors @
    List.map (mk_diag st) feedback


let get_info_messages st pos =
  match Option.append
    (Option.bind pos (Document.find_sentence_before_pos st.document) |> Option.map (fun ({ id } : Document.sentence) -> id))
    (CheckingManager.get_observe_id st.checking_state)
  with
  | None -> log.debug (fun () -> "get_messages: Could not find id");[]
  | Some id -> log.debug (fun () -> "get_messages: Found id");
    let info (lvl, _, _, _) =
      match lvl with
      | Feedback.Info -> true
      | _ -> false
    in
    let feedback = Document.feedback st.document id in
    let feedback = feedback |> List.filter info in
    List.map (fun (lvl,_oloc,_,msg) -> DiagnosticSeverity.of_feedback_level lvl, pp_of_rocqpp msg) feedback


let entries_for_request st =
  if is_parsing st then
    DocumentEntries.entries st.document
  else
    match !(st.folding_entries_cache) with
    | Some entries -> entries
    | None ->
      let entries = DocumentEntries.entries st.document in
      st.folding_entries_cache := Some entries;
      entries

let executed_ranges st =
  CheckingManager.executed_ranges st.document st.checking_state

let get_document_proofs st =
  ProverThread.try_run ~doc_id:st.feedback_pipe.doc_id ~name:"get_document_proofs" ~timeout:10.0 (fun () ->
    let processed_ranges = (executed_ranges st).processed in
    (* If the whole proof block is included in a processed range, it is fully checked. *)
    let is_range_checked proof_range =
      List.exists (fun processed_range -> Range.included ~in_:processed_range proof_range) processed_ranges
    in
    DocumentEntries.proof_blocks st.document (entries_for_request st) is_range_checked)
  |> get_interruptible_result

let get_document_symbols st =
  DocumentEntries.document_symbols (entries_for_request st)

let get_folding_ranges st =
  let folding_ranges = DocumentEntries.folding_ranges (entries_for_request st) in
  log.debug (fun () -> "Folding ranges: " ^ (string_of_int @@ List.length folding_ranges));
  folding_ranges

let get_selection_range (st : state) (pos : Position.t) : SelectionRange.t =
  let document = st.document in
  let sentence = Document.find_sentence_at_pos document pos in
  let document_range = SelectionRange.create ~range:(Document.range_of_document document) () in
  match sentence with
  | None -> document_range
  | Some { id } ->
    let range = Document.range_of_id document id in
    SelectionRange.create ~range ~parent:document_range ()

let get_next_range st pos =
  match Document.find_sentence_before_pos st.document pos with
  | None -> None
  | Some { stop; id } ->
      match Document.find_sentence_after st.document (stop+1) with
      | None -> Some (Document.range_of_id st.document id)
      | Some { id } -> Some (Document.range_of_id st.document id)

let get_previous_range st pos =
  match Document.find_sentence_before_pos st.document pos with
  | None -> None
  | Some { start; id } ->
      match Document.find_sentence_before st.document (start) with
      | None -> Some (Document.range_of_id st.document id)
      | Some { id } -> Some (Document.range_of_id st.document id)

let get_current_line_range st (pos: Position.t) =
  let doc = Document.raw_document st.document in
  let start = RawDocument.line_nonwhitespace_start doc pos.line in
  Range.create ~start:(Option.default pos start) ~end_:pos

let validate_document state (Document.{unchanged_id; invalid_ids; previous_document; parsed_document}) =
  let state = {state with document=parsed_document; folding_entries_cache = ref None} in
  (* this should be made in Document *)
  let old_schedule = Document.schedule previous_document in
  let rec invalidate_checked id state =
    let checking_state = CheckingManager.invalidate state.checking_state id in
    let document = Document.set_unchecked state.document id in
    let state = { state with document; checking_state } in
    let deps = Scheduler.dependents old_schedule id in
    Stateid.Set.fold invalidate_checked deps state in
  let state = Stateid.Set.fold invalidate_checked invalid_ids state in
  let checking_state = CheckingManager.reset_overview state.checking_state previous_document unchanged_id in
  let state = { state with checking_state; document_state = Parsed } in
  signal_parsed state

[%%if rocq ="8.18" || rocq ="8.19" || rocq ="8.20"]
let dirpath_of_top = Coqargs.dirpath_of_top
[%%else]
let dirpath_of_top = Coqinit.dirpath_of_top
[%%endif]

[%%if rocq ="8.18" || rocq ="8.19"]
let start_library ~top opts = Coqinit.start_library ~top opts
[%%else]
let start_library ~top opts = Coqinit.start_library ~intern:Vernacinterp.fs_intern ~top opts
[%%endif]

(* Runs on the prover thread, including the optional load-path refresh. *)
let initialize_library uri ~opts ~refresh_initial_state init_vs =
  let vst = match refresh_initial_state with
    | None -> init_vs
    | Some refresh -> refresh ()
  in
  Vernacstate.unfreeze_full_state vst;
  let top = dirpath_of_top (TopPhysical (DocumentUri.to_path uri)) in
  start_library ~top opts;
  Vernacstate.freeze_full_state ()

let run_prover ~doc_id ~name f =
  ProverThread.run ~doc_id ~name f
  |> Result.fold ~ok:(fun x -> x) ~error:(fun x -> CErrors.user_err x)

let local_feedback feedback_queue : event Sel.Event.t =
  Sel.On.queue_all ~name:"feedback" ~priority:PriorityManager.feedback feedback_queue
    (fun x xs -> LocalFeedback(x :: xs))

let install_feedback_listener doc_id send =
  Log.feedback_add_feeder_on_Message (fun route span doc lvl loc qf msg ->
    if lvl != Feedback.Debug && doc = doc_id then send (route,span,(lvl,loc, qf, msg)))

let interrupt_execution st = CheckingManager.interrupt_execution st.checking_state

let init_feedback_pipe ~doc_id =
  let sel_feedback_queue = Queue.create () in
  let rocq_feeder = install_feedback_listener doc_id (fun x -> Queue.push x sel_feedback_queue) in
  let feedback = local_feedback sel_feedback_queue in
  let sel_cancellation_handle = Sel.Event.get_cancellation_handle feedback in
  let feedback_pipe = {doc_id;sel_feedback_queue;rocq_feeder;sel_cancellation_handle;} in
  feedback_pipe, feedback

let init ?refresh_initial_state init_vs ~opts uri ~text =
  let doc_id = Utilities.fresh_doc_id () in
  let init_vs = run_prover ~doc_id ~name:"start_library" (fun () ->
    initialize_library uri ~opts ~refresh_initial_state init_vs) in
  let document = Document.create_document ~doc_id init_vs.Vernacstate.synterp text in
  let feedback_pipe, feedback_event = init_feedback_pipe ~doc_id in
  let checking_state = CheckingManager.init init_vs ~feedback_pipe in
  let parsebegin_event = mk_parsing_begin_event () in
  let state = { uri; opts; refresh_initial_state; init_vs; document; document_state = Parsing; folding_entries_cache = ref None; feedback_pipe; pending_feedback = []; checking_state; printing = Protocol.PrintingOptions.empty; parsed_resolver = None; deferred_requests = [] } in
  state, [parsebegin_event;feedback_event]

(* The printing flags overridden by the user hold from the start of the
   document, as if set on the command line, so that the output of commands
   like Check follows them too. [init_vs] itself is kept free of them, so
   that resetting once they are reset checks the document as written. *)
let with_printing_overrides ~printing init_vs =
  if Protocol.PrintingOptions.is_empty printing then init_vs
  else begin
    Vernacstate.unfreeze_full_state init_vs;
    Protocol.PrintingOptions.apply printing;
    Vernacstate.freeze_full_state ()
  end

type reset_snapshot = {
  reset_doc_id : document_id;
  reset_init_vs : Vernacstate.t;
  reset_start_vs : Vernacstate.t;
  reset_printing : Protocol.PrintingOptions.t;
}

let reset_task doc_id { uri; opts; refresh_initial_state; init_vs; printing; _ } () =
  let init_vs = match refresh_initial_state with
    | None -> init_vs
    | Some _ -> initialize_library uri ~opts ~refresh_initial_state init_vs
  in
  let start_vs = with_printing_overrides ~printing init_vs in
  { reset_doc_id = doc_id; reset_init_vs = init_vs; reset_start_vs = start_vs;
    reset_printing = printing }

let reset_needs_prover st =
  Option.has_some st.refresh_initial_state || not (Protocol.PrintingOptions.is_empty st.printing)

let prepare_reset st =
  Option.map (fun _ ->
    let doc_id = Utilities.fresh_doc_id () in
    ProverThread.eventually_run ~doc_id ~name:"reset" (reset_task doc_id st),
    (fun () -> ProverThread.interrupt ~doc_id)) st.refresh_initial_state

let install_reset snapshot st =
  let { reset_doc_id = doc_id; reset_init_vs = init_vs; reset_start_vs = start_vs; _ } = snapshot in
  let text = RawDocument.text (Document.raw_document st.document) in
  let document = Document.create_document ~doc_id start_vs.synterp text in
  CheckingManager.cancel_execution st.checking_state;
  Utilities.feedback_pipe_cleanup st.feedback_pipe;
  let feedback_pipe, feedback_event = init_feedback_pipe ~doc_id in
  let checking_state = CheckingManager.reset st.checking_state start_vs ~feedback_pipe in
  let st = { st with init_vs; document; checking_state; document_state = Parsing;
    folding_entries_cache = ref None; feedback_pipe; pending_feedback = [] } in
  st, [mk_parsing_begin_event (); feedback_event]

let finish_reset snapshot st =
  if snapshot.reset_printing <> st.printing then None
  else Some (install_reset snapshot st)

let reset st =
  let doc_id = Utilities.fresh_doc_id () in
  let task = reset_task doc_id st in
  let snapshot = if reset_needs_prover st then run_prover ~doc_id ~name:"reset" task else task () in
  install_reset snapshot st

let apply_text_edits state = function
  | [] -> state, []
  | edits ->
  (* Until we fix https://github.com/rocq-prover/rocq/issues/22041, this should stay commented:
     CheckingManager.interrupt_execution state.checking_state.
     Cancelling the event at least *)
  CheckingManager.cancel_execution state.checking_state;
  let apply_edit_and_shift_diagnostics_locs_and_overview state edit =
    let document, ({ RawDocument.stop; _ } as edit) = Document.apply_text_edit state.document edit in
    let offset = RawDocument.shift_after_stop edit in
    let document = Document.shift_feedbacks_and_checking_errors ~start:stop ~offset document in
    let checking_state = CheckingManager.shift_overview state.checking_state ~before:state.document ~after:document ~start:stop ~offset in
    {state with checking_state; document; document_state = Parsing; folding_entries_cache = ref None; pending_feedback = []}
  in
  let state = List.fold_left apply_edit_and_shift_diagnostics_locs_and_overview state edits in
  let sel_event = mk_parsing_begin_event () in
  state, [sel_event]

let handle_feedback_event state (_, id, msg) =
  let msg = Utilities.relocate_feedback (Document.ast_shift state.document id) msg in
  { state with document = Document.append_feedback state.document id msg }

let handle_feedback_events state feedback =
  match state.document_state with
  | Parsing -> { state with pending_feedback = state.pending_feedback @ feedback }
  | Parsed -> List.fold_left handle_feedback_event state feedback

let handle_event ev st =
  match ev with
  | LocalFeedback l ->
     let state = handle_feedback_events st l in
     (* Feedback only shows up as diagnostics, and Info feedback never does (see [all_diagnostics]) *)
     let should_show (_, _, (lvl, _, _, _)) = lvl <> Feedback.Info in
     let view_update = { highlights = false; diagnostics = List.exists should_show l } in
     make_handled_event ~state:(state, view_update) ~events:[local_feedback state.feedback_pipe.sel_feedback_queue] ()
  | ParseBegin ->
    let document, events = Document.validate_document st.document in
    let state = {st with document; document_state = Parsing; folding_entries_cache = ref None} in
    let events = inject_doc_events events in
    make_handled_event ~state:(state, full_view_update) ~events ()
  | DocumentEvent ev ->
    let document, events, parsing_end_info = Document.handle_event st.document ev in
    begin match parsing_end_info with
    | None ->
      let state = {st with document} in
      let events = inject_doc_events events in
      make_handled_event ~state:(state, no_view_update) ~events ()
    | Some parsing_end_info ->
      let st = validate_document st parsing_end_info in
      let checking_state, events = CheckingManager.validate_document st.document st.checking_state in
      let state = handle_feedback_events { st with checking_state; pending_feedback = [] } st.pending_feedback in
      make_handled_event ~state:(state, full_view_update) ~events:(inject_im_events events) ()
    end
  | InteractionManagerEvent ev ->
    let updates, handled_event = CheckingManager.handle_event ~uri:st.uri ~printing:st.printing st.document st.checking_state ev in
    let st = { st with document = List.fold_left Document.update_checked st.document updates } in
    (* CheckingManager returns a state whenever there are [updates], so the
       document changes only together with the checking state *)
    lift_handled_event (fun checking_state -> { st with checking_state })
      inject_im_events handled_event

let rocq_state_for st pos =
  let loc = RawDocument.loc_of_position (Document.raw_document st.document) pos in
  let sentence = Document.find_sentence_before st.document loc in
  let vs = Option.map (fun x -> Utilities.get_vernac_state x.Document.checked) sentence in
  let vs = Option.default st.init_vs @@ Option.flatten vs in
  vs

let print st pos ~pattern =
  let vs = rocq_state_for st pos in
  QueryManager.print ~doc_id:(Document.id st.document) ~printing:st.printing ~vs ~pattern

let search st ~id pos s =
  let vs = rocq_state_for st pos in
  QueryManager.search ~doc_id:(Document.id st.document) ~printing:st.printing ~vs ~id s

let locate st pos ~pattern =
  let vs = rocq_state_for st pos in
  QueryManager.locate ~doc_id:(Document.id st.document) ~printing:st.printing ~vs ~pattern

let check st pos ~pattern =
  let vs = rocq_state_for st pos in
  QueryManager.check ~doc_id:(Document.id st.document) ~printing:st.printing ~vs ~pattern

let jump_to_definition st pos =
  let vs = rocq_state_for st pos in
  QueryManager.jump_to_definition st.document vs pos

let definition_supported = QueryManager.definition_supported

let hover st pos =
  QueryManager.hover ~printing:st.printing st.document pos

let highlight st pos =
  QueryManager.highlight st.document pos

let about st pos ~pattern =
  let vs = rocq_state_for st pos in
  QueryManager.about ~doc_id:(Document.id st.document) ~printing:st.printing ~vs ~pattern

let get_completions st pos =
  let vs = rocq_state_for st pos in
  QueryManager.get_completions ~doc_id:(Document.id st.document) ~vs

(* Ignore nested proofs option (lives in STM) instead of failing with
   anomaly when it is set in a .vo we Require.
   cf #1060 *)

let warn_nested_proofs_opt =
  CWarnings.create ~name:"vsrocq-nested-proofs-flag"
    Pp.(fun () -> str "Flag \"Nested Proofs Allowed\" is ignored by VsRocq.")

let () =
  Goptions.declare_bool_option
    { optstage = Summary.Stage.Interp;
      optdepr  = None;
      optkey   = Vernac_classifier.stm_allow_nested_proofs_option_name;
      optread  = (fun () -> false);
      optwrite = (fun b -> if b then warn_nested_proofs_opt ()) }


let interpret_to_position pos =
  CheckingManager.interpret_to_position pos |> inject_im_events

let interpret_to_previous () = CheckingManager.interpret_to_previous () |> inject_im_events
let interpret_to_next () = CheckingManager.interpret_to_next () |> inject_im_events
let interpret_to_end () = CheckingManager.interpret_to_end () |> inject_im_events

let interpret_in_background st =
  let checking_state, events =
    CheckingManager.interpret_in_background st.document st.checking_state in
  {st with checking_state}, inject_im_events events

let observe_id_range st = CheckingManager.observe_id_range st.document st.checking_state

let get_messages st id = CheckingManager.get_messages st.document id
let reset_to_top st =
  { st with checking_state = CheckingManager.reset_to_top st.checking_state }

let refresh_proof_view st = CheckingManager.refresh_proof_view st.checking_state |> inject_im_events

let printing_options st pos =
  let vs = rocq_state_for st pos in
  QueryManager.printing_options ~doc_id:(Document.id st.document) ~printing:st.printing ~vs

let set_printing_option st name value =
  Result.map (fun printing -> { st with printing })
    (Protocol.PrintingOptions.set st.printing name value)

let reset_printing_options st = { st with printing = Protocol.PrintingOptions.empty }

module Internal = struct

  let document st = st.document

  let get_proof st id = CheckingManager.Internal.get_proof ~printing:st.printing st.document st.checking_state id

  let raw_document st =
    Document.raw_document st.document

  let observe_id st = CheckingManager.get_observe_id st.checking_state

  let folding_entries st = !(st.folding_entries_cache)

  let validate_document st parsing_end_info = validate_document st parsing_end_info

  let is_locally_executed st id =
    match Document.get_sentence st.document id with
    | Some { checked = Some (Success (Some _) | Failure (_,_,Some _)) } -> true
    | _ -> false

  let string_of_state st =
    let code_lines_by_id = Document.code_lines_sorted_by_loc st.document in
    let code_lines_by_end = Document.code_lines_by_end_sorted_by_loc st.document in
    let string_of_state id =
      if is_locally_executed st id then "(executed)"
      else if CheckingManager.Internal.is_remotely_executed st.checking_state id then "(executed in worker)"
      else "(not executed)"
    in
    let string_of_item item =
      Document.Internal.string_of_item item ^ " " ^
        match item with
        | Sentence { id } -> string_of_state id
        | ParsingError _ -> "(error)"
        | Comment _ -> "(comment)"
    in
    let string_by_id = String.concat "\n" @@ List.map string_of_item code_lines_by_id in
    let string_by_end = String.concat "\n" @@ List.map string_of_item code_lines_by_end in
    String.concat "\n" ["Document using sentences_by_id map\n"; string_by_id; "\nDocument using sentences_by_end map\n"; string_by_end]
    let inject_doc_events = inject_doc_events

end
