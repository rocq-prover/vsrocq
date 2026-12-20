open Constr
open Libnames
open Nametab
open Printer

open Ppx_yojson_conv_lib.Yojson_conv.Primitives


(** Builtin commands, flags, options, tables, tactics, and attributes *)

(*
  Some vernacular is implemented internally in Rocq and not visible as a normal definition
  that could be added to a completion database through standard scraping. Same goes for
  Ltac1 tactics, or attributes.

  To remedy this, we scrape the official documentation of Rocq and create indices of all
  of the built-in tactics, flags, commands, tables, options, and attributes. These indices are then loaded into
  vsrocqtop to serve these completions to the user.
*)

(* The grammar of the builtin item as defined in the official grammar *)
type builtin_syntax =
  | Literal of {
      value: string;
      subscript: string option;
    }
  | Reference of {
      value: string;
      subscript: string option;
    }
  | Alternative of {
      children: builtin_syntax list;
    }
  | Repeat of {
      min: int;
      max: int option;
      separator: string option;
      children: builtin_syntax list;
    }
[@@deriving of_yojson]

(* Pretty print of the builtin syntax item *)
let rec pp_builtin_syntax (syntax: builtin_syntax) : string =
  match syntax with
  | Literal { value; subscript } ->
      (match subscript with
      | Some sub -> Printf.sprintf "%s_%s" value sub
      | None -> value)
  | Reference { value; subscript } ->
      (match subscript with
      | Some sub -> Printf.sprintf "%s_%s" value sub
      | None -> value)
  | Alternative { children } ->
      String.concat "|" (List.map pp_builtin_syntax children)
  | Repeat { min; max; separator; children } ->
      let quant = match (min, max) with
        | (0, Some 1) -> "?"
        | (0, None) -> "*"
        | (1, None) -> "+"
        | (m, Some n) when m = n -> Printf.sprintf "{%d}" m
        | (m, Some n) -> Printf.sprintf "{%d,%d}" m n
        | (m, None) -> Printf.sprintf "{%d,}" m
      in
      let sep = Option.map (Printf.sprintf "[%s]") separator in
      let children_str = String.concat " " (List.map pp_builtin_syntax children) in
      Printf.sprintf "(%s)%s%s" children_str (Option.default "" sep) quant

(* Folds over a list by gathering a list while keeping track of an accumulator *)
let fold_gather f acc items =
    let (final_acc, mapped) = List.fold_left (fun acc item ->
      let (next_acc, mapped) = f (fst acc) item in
      (next_acc, mapped :: snd acc)
    ) (acc, []) items in
    (final_acc, List.rev mapped)

(* Snippet syntax following https://microsoft.github.io/language-server-protocol/specifications/lsp/3.17/specification/#snippet_syntax *)
let rec builtin_syntax_to_snippet (tabstop: int) (syntax: builtin_syntax) : int * string =
  match syntax with
  | Literal { value; subscript } ->
      (tabstop, match subscript with
      | Some sub -> Printf.sprintf "%s_%s" value sub
      | None -> value)
  | Reference { value; subscript } ->
      let default = (match subscript with
      | Some sub -> Printf.sprintf "%s_${%s}" value sub
      | None -> value) in
      (tabstop + 1, Printf.sprintf "${%d:%s}" tabstop default)
  | Alternative { children } ->
      (* snippet syntax for alternatives is not recursive, so we just show the pretty print of the syntax *)
      (tabstop+1, Printf.sprintf "${%d|%s|}" tabstop (String.concat "," (List.map pp_builtin_syntax children)))
  | Repeat { min; max=_; separator; children } ->
      (* build `min` times carrying on the tabstop *)
      let (next_tabstop, child_snippets) = fold_gather (fun tabstop _ ->
        let (next_tabstop, snippets) = fold_gather builtin_syntax_to_snippet tabstop children in
        (next_tabstop, String.concat " " snippets)
      ) tabstop (List.init min Fun.id) in
      let repeat_snippet = String.concat (Option.default "" separator) child_snippets in
      (next_tabstop, repeat_snippet)

let builtin_syntax_list_to_snippet (syntax_list: builtin_syntax list) : string =
  let top = snd (fold_gather builtin_syntax_to_snippet 1 syntax_list) in
  (* we assume all grammars have an implicit "." at the end *)
  String.concat " " (List.filter (fun s -> s <> "") top) ^ "."

(* Attributes are inserted inside [#[...]], so they are not followed by a
   ".". They also have different spacing between syntax nodes. *)
let attribute_syntax_list_to_snippet (syntax_list: builtin_syntax list) : string =
  let pieces =
    List.filter (fun s -> s <> "")
      (snd (fold_gather builtin_syntax_to_snippet 1 syntax_list))
  in
  let rec join acc = function
    | [] -> acc
    | ("(" :: ")" :: rest) -> join acc rest
    | ("," :: ")" :: rest) -> join acc (")" :: rest)
    | x :: ((y :: _) as rest) ->
      let space = match x, y with
        | ("(" | "[" | "#["), _ -> false
        | _, (")" | "]" | "," | "." | "(") -> false
        | _ -> true
      in
      join (acc ^ x ^ (if space then " " else "")) rest
    | [x] -> acc ^ x
  in
  join "" pieces

(* This is what is stored in the JSON index *)
type builtin_item_raw = {
  (* documentation file where this builtin is documented *)
  documentation_path: string;
  (* page anchor for this builtin in the documentation *)
  documentation_anchor: string;
  (* grammar *)
  syntax: builtin_syntax list;
  (* simplified documentation *)
  documentation: string;
} [@@deriving of_yojson]

type builtin_item_kind =
  | Command
  | Flag
  | Option
  | Table
  | Attribute
  | Tactic

(* We extend the raw item with additional computed fields *)
type builtin_item = {
  raw: builtin_item_raw;
  (* human-friendly label *)
  label: string;
  kind: builtin_item_kind;
  (* snippet syntax *)
  snippet: string;
  (* URL to the documentation page *)
  documentation_url: string;
}


(* The doc version should agree with what indices we have loaded *)
[%%if rocq = "9.3"]
let doc_version = "V9.3"
[%%else]
(* TODO: Until 9.3 is not released in the refman, we point to 9.2 *)
let doc_version = "V9.2.0"
[%%endif]

let documentation_url_of_item (item: builtin_item_raw) : string =
  Printf.sprintf "https://rocq-prover.org/doc/%s/refman/%s.html#%s" doc_version item.documentation_path item.documentation_anchor

let promote_builtin_raw (raw: builtin_item_raw) (label: string) (kind: builtin_item_kind) : builtin_item =
  let snippet = match kind with
    | Attribute -> attribute_syntax_list_to_snippet raw.syntax
    | Command | Flag | Option | Table | Tactic -> builtin_syntax_list_to_snippet raw.syntax
  in
  {
    raw;
    label;
    kind;
    snippet;
    documentation_url = documentation_url_of_item raw;
  }

type builtin_index = builtin_item list

module BuiltinIndices = struct
  type t = {
    commands: builtin_index;
    flags: builtin_index;
    options: builtin_index;
    tables: builtin_index;
    attributes: builtin_index;
    tactics: builtin_index;
  }

  let load_builtin_index (kind: builtin_item_kind) (json_str: string) : builtin_index =
    let json = Yojson.Safe.from_string json_str in
    let pairs = Yojson.Safe.Util.to_assoc json in
    List.map (fun (key, json_value) ->
      let raw = builtin_item_raw_of_yojson json_value in
      promote_builtin_raw raw key kind
    ) pairs

  [%%if rocq = "9.3"]
  let v: t = {
    commands = load_builtin_index Command [%blob "indices/9.3/cmdindex.json"];
    flags = load_builtin_index Flag [%blob "indices/9.3/flagindex.json"];
    options = load_builtin_index Option [%blob "indices/9.3/optindex.json"];
    tables = load_builtin_index Table [%blob "indices/9.3/tableindex.json"];
    attributes = load_builtin_index Attribute [%blob "indices/9.3/attrindex.json"];
    tactics = load_builtin_index Tactic [%blob "indices/9.3/tacnindex.json"];
  }
  [%%else]
  (* For version for which we do not have JSON indices, we load the v9.3 indices. *)
  (* This will of course lead to situations where we suggest to the user something *)
  (* that is potentially non-existent or outdated, but this experience is better *)
  (* than giving the user nothing. *)
  let v: t = {
    commands = load_builtin_index Command [%blob "indices/9.3/cmdindex.json"];
    flags = load_builtin_index Flag [%blob "indices/9.3/flagindex.json"];
    options = load_builtin_index Option [%blob "indices/9.3/optindex.json"];
    tables = load_builtin_index Table [%blob "indices/9.3/tableindex.json"];
    attributes = load_builtin_index Attribute [%blob "indices/9.3/attrindex.json"];
    tactics = load_builtin_index Tactic [%blob "indices/9.3/tacnindex.json"];
  }
  [%%endif]
end

let pp_builtin_syntax_list (syntax_list: builtin_syntax list) : string =
  String.concat " " (List.map pp_builtin_syntax syntax_list)

let builtin_kind_priority = function
  | Command -> 0
  | Tactic -> 1
  | Flag -> 2
  | Option -> 3
  | Table -> 4
  | Attribute -> 5

let builtin_kind_name = function
  | Command -> "Command"
  | Flag -> "Flag"
  | Option -> "Option"
  | Table -> "Table"
  | Attribute -> "Attribute"
  | Tactic -> "Tactic"

let rec drop_while p = function
  | [] -> []
  | x :: xs as l -> if p x then drop_while p xs else l

(*
  Syntax of options and tables has the grammar of the value at the end.
  For example: `Inline Level @natural`. But for commands like `Unset` or `Test`,
  we do not want a value to be provided. Here we remove the grammar for the value
  from a syntax list.
*)
let trim_option_value (s: builtin_syntax list): builtin_syntax list =
  match List.rev s with
  | [] -> []
  (* sometimes a value is something like `"@goal_selector"` *)
  | Literal {value = "\"" } :: tl ->
    List.rev @@ List.tl @@ drop_while (function Literal {value = "\""} -> false | _ -> true) tl
  (* if the syntax already does not specify a value, we leave it as-is *)
  | Literal {value = _ } :: _ -> s
  | _ :: tl -> List.rev tl

let builtin_trim_option_value (b: builtin_item): builtin_item =
  {b with raw = {b.raw with syntax = trim_option_value b.raw.syntax}}

let extend (prefix: string) (b: builtin_item) : builtin_item =
  promote_builtin_raw
    {b.raw with syntax = (Literal {value = prefix; subscript = None}) :: b.raw.syntax}
    (prefix ^ " " ^ b.label) b.kind

(* Every builtin item offered by completions as a vernac command: the raw
   commands, the flags/options/tables extended with their command word, and the
   [Attributes] command extensions of attributes. *)
let builtin_vernac_items = lazy (
  let commands = BuiltinIndices.v.commands in
  let opts_no_val = List.map builtin_trim_option_value BuiltinIndices.v.options in
  let tbls_no_val = List.map builtin_trim_option_value BuiltinIndices.v.tables in
  let sets = List.map (extend "Set") (BuiltinIndices.v.flags @ BuiltinIndices.v.options) in
  let unsets = List.map (extend "Unset") (BuiltinIndices.v.flags @ opts_no_val) in
  let adds = List.map (extend "Add") BuiltinIndices.v.tables in
  let removes = List.map (extend "Remove") BuiltinIndices.v.tables in
  let tests = List.map (extend "Test") (BuiltinIndices.v.flags @ opts_no_val @ tbls_no_val) in
  let print_tables = List.map (extend "Print Table") tbls_no_val in
  let attribute_commands =
    List.map (fun b ->
      let b = extend "Attributes" b in
      { b with snippet = b.snippet ^ "." }
    ) BuiltinIndices.v.attributes
  in
  commands @ sets @ unsets @ adds @ removes @ tests @ print_tables @ attribute_commands
)

let all_builtin_completion_items () =
  let v = BuiltinIndices.v in
  Lazy.force builtin_vernac_items
  @ v.attributes @ v.tactics

let is_ident_char c =
  match c with
  | 'a'..'z' | 'A'..'Z' | '0'..'9' | '_' | '\'' -> true
  | _ -> false

(* Finds the builtin whose label covers the word under [loc]. A label covers
   the word when it occurs in the text with word boundaries and its span
   contains the word: so hovering `Proof` in `Set Default Proof Mode` finds
   `Set Default Proof Mode` rather than the `Proof` command, and hovering
   `Language` in `Extraction Language` finds the multi-word command. The
   longest covering label wins. Labels with parenthesized suffixes also match
   by their leading identifier, so `#[universes]` finds
   `universes(polymorphic)`; a plain label like `exact` wins over
   `exact (ssreflect)`. *)
let builtin_item_at ~text ~loc : builtin_item option =
  let len = String.length text in
  let loc = max 0 (min loc len) in
  let word_start = ref loc in
  while !word_start > 0 && is_ident_char text.[!word_start - 1] do decr word_start done;
  let word_start = !word_start in
  let word_end = ref loc in
  while !word_end < len && is_ident_char text.[!word_end] do incr word_end done;
  let word_end = !word_end in
  let word = String.sub text word_start (word_end - word_start) in
  let leading_ident label =
    let n = String.length label in
    let rec loop i = if i < n && is_ident_char label.[i] then loop (i + 1) else i in
    String.sub label 0 (loop 0)
  in
  let boundary_before i = i <= 0 || not (is_ident_char text.[i - 1]) in
  let boundary_after i = i >= len || not (is_ident_char text.[i]) in
  let covers_word label =
    let n = String.length label in
    n >= word_end - word_start &&
    let is_match start =
      start >= 0 && start + n <= len
      && String.sub text start n = label
      && boundary_before start && boundary_after (start + n)
    in
    let start_min = max 0 (word_end - n) in
    let rec try_start s =
      if s > word_start then false
      else if is_match s then true
      else try_start (s + 1)
    in
    try_start start_min
  in
  let match_score (item : builtin_item) : (int * int) option =
    let label = item.label in
    let n = String.length label in
    if covers_word label then Some (0, -n)
    else if leading_ident label = word then Some (1, n)
    else None
  in
  all_builtin_completion_items ()
  |> List.filter_map (fun item ->
    Option.map (fun score -> item, score) (match_score item))
  |> List.sort (fun (a, (group_a, len_a)) (b, (group_b, len_b)) ->
    let by_group = Int.compare group_a group_b in
    if by_group <> 0 then by_group else
    let by_length = Int.compare len_a len_b in
    if by_length <> 0 then by_length else
    Int.compare (builtin_kind_priority a.kind) (builtin_kind_priority b.kind))
  |> function [] -> None | (item, _) :: _ -> Some item

let builtin_hover_markdown (item : builtin_item) : string =
  let header = Printf.sprintf "**%s** `%s`" (builtin_kind_name item.kind) item.label in
  let syntax = pp_builtin_syntax_list item.raw.syntax in
  let doc = item.raw.documentation in
  let parts =
    [header]
    @ (if syntax = "" then [] else ["```rocq\n" ^ syntax ^ "\n```"])
    @ (if String.trim doc = "" then [] else [doc])
    @ [Printf.sprintf "[See full docs](%s)" item.documentation_url]
  in
  String.concat "\n\n" parts

(** Completion items *)
(*
  We define completion items which may either come from the library itself (for
  example defined by the user or from an external library) or from the builtin
  index prepared above.
*)

type completion_level =
  Fully
  | Partially
  | No_completion

let symbol_prefix (completes: completion_level option) =
  match completes with
  | None -> ""
  | Some level -> match level with
    | Fully -> "★ "
    | Partially -> "☆ "
    | No_completion -> ""

type completion_item_lib = {
  ref : Names.GlobRef.t;
  path : full_path;
  typ : types;
  env : Environ.env;
  sigma : Evd.evar_map;
  completes : completion_level option;
  mutable debug_info : string;
}

type completion_item =
  | Library of completion_item_lib
  | Builtin of builtin_item

let mk_completion_item_lib sigma ref env (c : constr) : completion_item_lib =
  {
    ref;
    path = path_of_global ref;
    typ = c;
    env;
    sigma;
    completes = None;
    debug_info = "";
  }

let pp_completion_item_lib (item : completion_item_lib) : (string * string * string * string * string) =
  let pr = pr_global item.ref in
  let name = Pp.string_of_ppcmds pr in
  let path = string_of_path item.path in
  let typ = Pp.string_of_ppcmds (pr_ltype_env item.env item.sigma item.typ) in
  (Printf.sprintf "%s%s" (symbol_prefix item.completes) name, name, typ, path, item.debug_info)
