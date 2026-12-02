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

[%%import "vsrocq_config.mlh"]

open Protocol.LspWrapper
open Protocol.Printing
open Types

let log = Log.mk_log "queryManager"

let context_of_vernac_state ?(printing = Protocol.PrintingOptions.empty) (st : Vernacstate.t) =
  let st = st.Vernacstate.interp in
  Vernacstate.Interp.unfreeze_interp_state st;
  Protocol.PrintingOptions.apply printing;
  begin match st.lemmas with
  | None ->
    let env = Global.env () in
    let sigma = Evd.from_env env in
    sigma, env
  | Some lemmas ->
    let open Declare in
    let open Vernacstate in
    lemmas |> LemmaStack.with_top ~f:Proof.get_current_context
  end


[%%if rocq ="8.18" || rocq ="8.19"]
[%%elif rocq ="8.20"]
  let parsable_make = Pcoq.Parsable.make
  let unfreeze = Pcoq.unfreeze
  let entry_parse = Pcoq.Entry.parse
[%%else]
  let parsable_make = Procq.Parsable.make
  let unfreeze = Procq.unfreeze
  let entry_parse = Procq.Entry.parse
[%%endif]

[%%if rocq ="8.18" || rocq ="8.19"]
let parse_entry st entry pattern =
  let pa = Pcoq.Parsable.make (Gramlib.Stream.of_string pattern) in
  Vernacstate.Parser.parse (Utilities.vernacstate_synterp_parsing st) entry pa
[%%else]
let parse_entry st entry pattern =
  let pa = parsable_make (Gramlib.Stream.of_string pattern) in
  unfreeze (Utilities.vernacstate_synterp_parsing st);
  entry_parse entry pa
[%%endif]

[%%if rocq ="8.18" || rocq ="8.19" || rocq ="8.20"]
  let smart_global = Pcoq.Prim.smart_global
[%%else]
  let smart_global = Procq.Prim.smart_global
[%%endif]


[%%if rocq ="8.18" || rocq ="8.19" || rocq ="8.20"]
  let lconstr = Pcoq.Constr.lconstr
[%%else]
  let lconstr = Procq.Constr.lconstr
[%%endif]



[%%if rocq ="8.18" || rocq ="8.19"]
let print_located_qualid _ qid = Prettyp.print_located_qualid qid
[%%else]
let print_located_qualid = Prettyp.print_located_qualid
[%%endif]

[%%if rocq ="8.18" || rocq ="8.19" || rocq = "8.20" || rocq = "9.0" || rocq = "9.1"]
let pr_glob_without_symbols env sigma c =
  Constrextern.without_symbols (Printer.pr_glob_constr_env env sigma) c
[%%else]
let pr_glob_without_symbols env sigma c =
  let flags = PrintingFlags.Extern.current() in
  let flags = { flags with notations = false } in
  Printer.pr_glob_constr_env ~flags env sigma c
[%%endif]

(**************************************************************************)

let about ~printing vs ~pattern =
  (* TODO: run in execmanager *)
  let sigma, env = context_of_vernac_state ~printing vs in
    try
      let ref_or_by_not = parse_entry vs (smart_global) pattern in
      let udecl = None (* TODO? *) in
      Ok (pp_of_rocqpp @@ Prettyp.print_about env sigma ref_or_by_not udecl)
    with e ->
      let e, info = Exninfo.capture e in
      let message = Pp.string_of_ppcmds @@ CErrors.iprint (e, info) in
      Error ({message; code=None})


(** Try to generate hover text from [pattern] the context of the given [sentence] *)
let hover_of_sentence ~printing pattern = function
  | None -> None
  | Some sentence ->
    match Utilities.get_vernac_state sentence.Document.checked with
    | None -> None
    | Some vs ->
      let sigma, env = context_of_vernac_state ~printing vs in
      try
        let ref_or_by_not = parse_entry vs (smart_global) pattern in
        Language.Hover.get_hover_contents env sigma ref_or_by_not
      with e ->
        let e, info = Exninfo.capture e in
        log.debug (fun () -> Printf.sprintf "hover on %s failed, showing nothing: %s" pattern (Pp.string_of_ppcmds (CErrors.iprint (e, info))));
        None

let hover ~printing document pos =
  (* Tries to get hover at three difference places:
     - At the start of the current sentence
     - At the start of the next sentence (for symbols defined in the current sentence)
       e.g. Definition, Inductive
     - At the next QED (for symbols defined after proof), if the next sentence
       is in proof mode e.g. Lemmas, Definition with tactics *)
  let raw = Document.raw_document document in
  let loc = RawDocument.loc_of_position raw pos in
  let opattern = RawDocument.word_at_loc raw loc in
  let osentence = Document.find_sentence document loc in
  let otoken = Option.bind osentence (fun s -> Document.token_at_loc s loc) in
  match opattern, otoken with
  (* if the location has no associated token (eg. a comment) or it is a string literal, we ignore it *)
  | None, _ | _, None | _, Some (Tok.STRING _) -> log.debug (fun () -> "hover: no hoverable item found at cursor"); None
  | Some pattern, _ ->
    log.debug (fun () -> "hover: found word at cursor: \"" ^ pattern ^ "\"");
    (* hover at previous sentence *)
    match hover_of_sentence ~printing pattern (Document.find_sentence_before_pos document pos) with
    | Some _ as x -> x
    | None ->
    match Document.find_sentence_after_pos document pos with
    | None -> None (* Skip if no next sentence *)
    | Some sentence as opt ->
    (* hover at next sentence *)
    match hover_of_sentence ~printing pattern opt with
    | Some _ as x -> x
    | None ->
    match sentence.ast with
    | Error _ -> None
    | Parsed ast ->
      match ast.classification with
    (* next sentence in proof mode, hover at qed *)
      | VtProofStep _ | VtStartProof _ ->
        hover_of_sentence ~printing pattern (Document.find_next_qed_pos document pos)
      | _ -> None

(* Within a list of tokens, find all that are identifiers whose name is `ident` *)
let find_all_ident (tokens: (Loc.t * Tok.t) list) (ident: string) : Loc.t list =
  List.filter_map (fun (loc, tok) ->
    match tok with
    | Tok.IDENT s
    | Tok.FIELD s when s = ident -> Some loc
    | _ -> None) tokens

(* We perform syntactic highlight of all identifiers that are the same as the word at `pos` *)
let highlight document pos =
  let raw = Document.raw_document document in
  let loc = RawDocument.loc_of_position raw pos in
  let osentence = Document.find_sentence document loc in
  let otoken = Option.bind osentence (fun s -> Document.token_at_loc s loc) in
  match otoken with
  | None -> log.debug (fun () -> "highlight: no item found at cursor"); []
  | Some (Tok.IDENT pattern) | Some (Tok.FIELD pattern) ->
    log.debug (fun () -> "highlight: found token at cursor: \"" ^ pattern ^ "\"");
    let sentences = Document.sentences document in
    let tokens = List.concat_map Document.tokens_of_sentence sentences in
    let locs = find_all_ident tokens pattern in
    List.map (RawDocument.range_of_loc raw) locs
  | Some token -> log.debug (fun () -> "highlight: token at cursor is not an identifier: " ^ Tok.extract_string false token); []

[%%if rocq ="8.18" || rocq ="8.19" || rocq ="8.20"]
let definition_supported = false
let jump_to_definition _ _ _ = None
[%%else]
let definition_supported = true

(* Identifiers declared by a sentence, as computed by Rocq's classifier *)
let declared_ids (sentence : Document.sentence) =
  match sentence.ast with
  | Document.Error _ -> []
  | Document.Parsed { classification = Vernacextend.VtStartProof (_, ids) }
  | Document.Parsed { classification = Vernacextend.VtSideff (ids, _) } -> ids
  | Document.Parsed _ -> []

(* Finds [name] in the current document, given the location [loc] that Rocq
   recorded for it.
   [loc] holds the offsets the identifier had when its sentence was executed.
   Editing the text above an executed sentence moves it without executing it
   again, so [loc] can be outdated. We hence only trust it if it still
   designates [name], and otherwise look for the closest sentence declaring
   [name]. *)
let definition_in_document document name (loc : Loc.t) =
  let raw = Document.raw_document document in
  if String.equal (RawDocument.string_in_range raw loc.bp loc.ep) name then
    Some loc
  else
    let id = Names.Id.of_string name in
    let distance (l : Loc.t) = abs (l.bp - loc.bp) in
    let closest best sentence =
      if not (List.exists (Names.Id.equal id) (declared_ids sentence)) then best
      else
        match find_all_ident (Document.tokens_of_sentence sentence) name, best with
        | [], _ -> best
        | l :: _, Some b when distance b <= distance l -> best
        | l :: _, _ -> Some l
    in
    List.fold_left closest None (Document.sentences document)

(* The result is [range, Some file] for a definition in another file and
   [range, None] for a definition in the current document *)
let jump_to_definition document vs pos  =
  let _side_effect_needed_ = context_of_vernac_state vs in
  let raw = Document.raw_document document in
  let loc = RawDocument.loc_of_position raw pos in
  let opattern = RawDocument.word_at_loc raw loc in
  let osentence = Document.find_sentence document loc in
  let otoken = Option.bind osentence (fun s -> Document.token_at_loc s loc) in
  match opattern, otoken with
  (* if the location has no associated token (eg. a comment) or it is a string literal, we ignore it *)
  | None, _ | _, None | _, Some (Tok.STRING _) -> log.debug (fun () -> "jumpToDef: no jumpable item found at cursor"); None
  | Some pattern, _ ->
    log.debug (fun () -> "jumpToDef: found word at cursor: \"" ^ pattern ^ "\"");
    try
    let qid = parse_entry vs (Procq.Prim.qualid) pattern in
      let ref = Nametab.locate_extended qid in
        match Nametab.cci_src_loc ref with
          | None -> None
          | Some loc ->
            begin match loc.Loc.fname with
              | Loc.ToplevelInput | InFile  { dirpath = None } ->
                let name = Names.Id.to_string (Libnames.qualid_basename qid) in
                definition_in_document document name loc |>
                Option.map (fun loc -> RawDocument.range_of_loc raw loc, None)
              | InFile { dirpath = Some dp } ->
                  let f = Loadpath.locate_absolute_library @@ Libnames.dirpath_of_string dp in
                  begin match f with
                    | Ok f ->
                      let f =  Filename.remove_extension f ^ ".v" in
                      (if Sys.file_exists f then
                        let start_pos = Position.create ~character:(loc.bp - loc.bol_pos) ~line:(loc.line_nb - 1) in
                        let end_pos = Position.create ~character:(loc.ep - loc.bol_pos) ~line:(loc.line_nb - 1) in
                        let range = Range.create ~start:start_pos ~end_:end_pos in
                        Some (range, Some f)
                      else
                        None
                      )
                    | Error _ -> None
                  end
            end
        with e ->
          let e, info = Exninfo.capture e in
          log.error (fun () -> Printf.sprintf "jump to definition failed, returning no location: %s" (Pp.string_of_ppcmds (CErrors.iprint (e, info)))); None

[%%endif]


let check ~printing ~vs ~pattern =
  let sigma, env = context_of_vernac_state ~printing vs in
  let rc = parse_entry vs lconstr pattern in
  try
    let redexpr = None in
    Ok (pp_of_rocqpp @@ Vernacentries.check_may_eval env sigma redexpr rc)
  with e ->
    let e, info = Exninfo.capture e in
    let message = Pp.string_of_ppcmds @@ CErrors.iprint (e, info) in
    Error ({message; code=None})

let locate ~printing ~vs ~pattern =
  let sigma, env = context_of_vernac_state ~printing vs in
  match parse_entry vs (smart_global) pattern with
  | { v = AN qid } -> Ok (pp_of_rocqpp @@ print_located_qualid env qid)
  | { v = ByNotation (ntn, sc)} ->
    Ok( pp_of_rocqpp @@ Notation.locate_notation
      (pr_glob_without_symbols env sigma) ntn sc)

let search ~printing ~vs ~id pattern =
  let sigma, env = context_of_vernac_state ~printing vs in
  let query, r = parse_entry vs (G_vernac.search_queries) pattern in
  SearchQuery.interp_search ~id env sigma query r

(* Feedback for this document id is ignored by the documents, so that the
   output of a query does not end up in their messages. *)
let query_doc_id = -1

(* Runs the command [Print pattern] in [vs] and returns what it prints, eg.
   for [foo], [Options] or [Assumptions foo]. Rocq parses the command, so that
   [pattern] can be any argument of [Print]. The command is interpreted rather
   than reimplemented, as most [Print] commands are implemented in
   [Vernacentries] and not exported. Only commands that Rocq classifies as
   queries are run, so that printing has no effect on the document. *)
let print ~printing ~vs ~pattern =
  let pattern = String.trim pattern in
  let command = "Print " ^ pattern ^ if String.ends_with ~suffix:"." pattern then "" else "." in
  let ast = parse_entry vs (Pvernac.main_entry (Some (Synterp.get_default_proof_mode ()))) command in
  let is_query = function
    (* [Print Table] only prints, though Rocq classifies it as a side effect *)
    | { CAst.v = { Vernacexpr.expr = VernacSynPure (VernacPrintOption _) } } -> true
    | ast -> Vernac_classifier.classify_vernac ast = Vernacextend.VtQuery in
  match ast with
  | Some ast when is_query ast ->
    let entry = Document.get_entry ast in
    (* The printing flags overridden by the user are re-applied on top of [vs],
       as [interp_entry] restores the whole state of [vs]. *)
    Vernacstate.unfreeze_full_state vs;
    Protocol.PrintingOptions.apply printing;
    let st = Vernacstate.freeze_full_state () in
    let output = ref [] in
    let feeder = Log.feedback_add_feeder_on_Message (fun _route _span doc lvl _loc _qf msg ->
      if doc = query_doc_id && lvl <> Feedback.Debug then output := msg :: !output) in
    Feedback.set_id_for_feedback query_doc_id Stateid.dummy;
    Fun.protect ~finally:(fun () -> Feedback.del_feeder feeder) (fun () ->
      ignore (Vernacinterp.interp_entry ~st entry));
    Ok (pp_of_rocqpp @@ Pp.prlist_with_sep Pp.fnl (fun x -> x) (List.rev !output))
  | _ -> CErrors.user_err Pp.(str "Not a query: " ++ str command)

let get_completions ~vs =
  let settings = ExecutionManager.get_options () in
  CompletionSuggester.get_completions settings.completion_options vs

let printing_options ~printing ~vs =
  let _side_effect_needed_ = context_of_vernac_state ~printing vs in
  Protocol.PrintingOptions.list printing

(**************************************************************************)

let to_types_error = function
  | Terminated (Ok x) -> Ok x
  | Terminated (Error x) -> (Error x)
  | Interrupted -> Error ({message = "Interrupted"; code=None})
  | Aborted message ->
      let message = Pp.string_of_ppcmds message in
      Error ({message; code=None})

let to_list = function
  | Terminated x -> x
  | Aborted _ | Interrupted -> []

let to_option = function
  | Terminated x -> Some x
  | Aborted _ | Interrupted -> None


(* how long a query can take *)
let timeout = 0.2

let check ~doc_id ~printing ~vs ~pattern =
  ProverThread.try_run ~doc_id ~name:"check" ~timeout (fun () -> check ~printing ~vs ~pattern) |>
  to_types_error

let jump_to_definition document vs pos =
  ProverThread.try_run ~doc_id:(Document.id document) ~name:"jump_to_definition" ~timeout
    (fun () -> jump_to_definition document vs pos) |>
  to_option |> Option.flatten |>
  Option.map (fun (range, file) -> range, Option.map DuneInteraction.prefer_source file)

let locate ~doc_id ~printing ~vs ~pattern =
  ProverThread.try_run ~doc_id ~name:"locate" ~timeout (fun () -> locate ~printing ~vs ~pattern) |>
  to_types_error

let search ~doc_id ~printing ~vs ~id pattern =
  ProverThread.try_run ~doc_id ~name:"search" ~timeout:0.5 (fun () -> search ~printing ~vs ~id pattern) |>
  to_list

let print ~doc_id ~printing ~vs ~pattern =
  ProverThread.try_run ~doc_id ~name:"print" ~timeout (fun () -> print ~printing ~vs ~pattern) |>
  to_types_error

let hover ~printing document pos =
  ProverThread.try_run ~doc_id:(Document.id document) ~name:"hover" ~timeout
    (fun () -> hover ~printing document pos) |>
  to_option |> Option.flatten

let highlight document pos =
  ProverThread.try_run ~doc_id:(Document.id document) ~name:"highlight" ~timeout
    (fun () -> highlight document pos) |> to_list

let about ~doc_id ~printing ~vs ~pattern =
  ProverThread.try_run ~doc_id ~name:"about" ~timeout (fun () -> about ~printing vs ~pattern) |>
  to_types_error

let printing_options ~doc_id ~printing ~vs =
  ProverThread.try_run ~doc_id ~name:"printing_options" ~timeout (fun () -> printing_options ~printing ~vs) |>
  to_list

let get_completions ~doc_id ~vs =
  ProverThread.try_run ~doc_id ~name:"get_completions" ~timeout:0.5 (fun () -> get_completions ~vs) |>
  to_list
