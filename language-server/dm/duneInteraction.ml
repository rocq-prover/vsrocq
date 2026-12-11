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
(*                                                                        *)
(**************************************************************************)

let log = Log.mk_log "duneInteraction"

open Sexplib

(** The value of the field [name] of a Dune rule, printed by [dune rules] as
    an association list *)
let rule_field name = function
  | Sexp.List fields ->
    List.find_map (function
      | Sexp.List [Sexp.Atom key; value] when String.equal key name -> Some value
      | _ -> None) fields
  | Sexp.Atom _ -> None

(** Return the source copied to [file] when Dune returned one copy rule whose
    dependencies include that source file. Actions other than a direct copy
    cannot establish a source-file mapping. *)
let source_of_rules ~file = function
  | [rule] ->
    begin match rule_field "action" rule, rule_field "deps" rule with
    | Some (Sexp.List [Sexp.Atom "copy"; Sexp.Atom source; Sexp.Atom target]),
      Some (Sexp.List deps) when String.equal file target ->
      let is_source_dependency = function
        | Sexp.List [Sexp.Atom "File"; Sexp.List [Sexp.Atom "In_source_tree"; Sexp.Atom dependency]] ->
          String.equal source dependency
        | _ -> false
      in
      if List.exists is_source_dependency deps then Some source else None
    | _ -> None
    end
  | _ -> None

let path_relative_to root file =
  let prefix = if root = Filename.dir_sep then root else root ^ Filename.dir_sep in
  let length = String.length prefix in
  if String.length file >= length && String.sub file 0 length = prefix
  then Some (String.sub file length (String.length file - length))
  else None

(** Find the root that owns a standard Dune build artifact. *)
let rec build_root directory =
  if Filename.basename directory = "_build" then Some (Filename.dirname directory)
  else
    let parent = Filename.dirname directory in
    if parent = directory then None else build_root parent

(* Dune rules do not change while this language-server process is running. *)
let sources : (string, string option) Hashtbl.t = Hashtbl.create 7

(** Resolve Dune beside an absolute [vsrocqtop] executable, otherwise use the
    inherited [PATH] *)
let resolve_command () =
  let environment = Unix.environment () in
  if Filename.is_relative Sys.executable_name then
    "dune", environment
  else
  let directory = Filename.dirname Sys.executable_name in
  let dune = Filename.concat directory "dune" in
  if Sys.file_exists dune then begin
    let path =
      match Sys.getenv_opt "PATH" with
      | Some path when path <> "" -> directory ^ ":" ^ path
      | _ -> directory
    in
    let found_path = ref false in
    let environment =
      Array.map (fun variable ->
        if String.starts_with ~prefix:"PATH=" variable then begin
          found_path := true;
          "PATH=" ^ path
        end else
          variable)
        environment
    in
    let environment =
      if !found_path then environment else Array.append environment [| "PATH=" ^ path |]
    in
    dune, environment
  end else
    "dune", environment

(** Query Dune for the source copied to [file] *)
let source_of_file ~root file =
  try
    let dune, environment = resolve_command () in
    let stdout_read, stdout_write = Unix.pipe () in
    let stderr = Unix.openfile Filename.null [Unix.O_WRONLY] 0 in
    (* The rules are printed as S-expressions: --format=json requires Dune 3.22 *)
    let process =
      try Unix.create_process_env dune
        [| dune; "rules"; "--root"; root; "--display=quiet"; file |]
        environment Unix.stdin stdout_write stderr
      with error ->
        Unix.close stdout_read;
        Unix.close stdout_write;
        Unix.close stderr;
        raise error
    in
    Unix.close stdout_write;
    Unix.close stderr;
    let stdout = Unix.in_channel_of_descr stdout_read in
    let rules =
      Fun.protect ~finally:(fun () -> close_in_noerr stdout) (fun () ->
        try Some (Sexp.input_sexps stdout) with
        | error ->
          log.debug (fun () -> "Cannot decode Dune rules: " ^ Printexc.to_string error);
          None)
    in
    begin match snd (Unix.waitpid [] process), rules with
    | Unix.WEXITED 0, Some rules -> source_of_rules ~file rules
    | status, _ ->
      log.debug (fun () -> "Dune rules failed for " ^ file ^ ": " ^
        match status with
        | Unix.WEXITED code -> "exit " ^ string_of_int code
        | Unix.WSIGNALED signal -> "signal " ^ string_of_int signal
        | Unix.WSTOPPED signal -> "stopped by signal " ^ string_of_int signal);
      None
    end
  with
  | Unix.Unix_error (error, function_name, argument) ->
    log.debug (fun () -> "Cannot run Dune " ^ function_name ^ "(" ^ argument ^ "): " ^
      Unix.error_message error);
    None
  | Sys_error message ->
    log.debug (fun () -> "Cannot read Dune rules: " ^ message);
    None

(** Return the source file Dune copied to [file], or [file] when Dune cannot
    provide a verified source mapping. *)
let prefer_source file =
  match Hashtbl.find_opt sources file with
  | Some (Some source) -> source
  | Some None -> file
  | None ->
    let source =
      let cwd = Unix.getcwd () in
      let absolute_file = if Filename.is_relative file then Filename.concat cwd file else file in
      let root = Option.default cwd (build_root (Filename.dirname absolute_file)) in
      match path_relative_to root absolute_file with
      | None -> None
      | Some relative_file ->
        match source_of_file ~root relative_file with
        | Some source ->
          let source = if Filename.is_relative source then Filename.concat root source else source in
          if Sys.file_exists source then Some source else None
        | None -> None
    in
    Hashtbl.replace sources file source;
    Option.default file source

(** Parser details exposed only for focused unit tests. *)
module Internal = struct
  let source_of_rules = source_of_rules
end
