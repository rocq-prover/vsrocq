open Base
open Dm

let lit value = CompletionItems.Literal { value; subscript = None }
let ref_ value = CompletionItems.Reference { value; subscript = None }
let opt children =
  CompletionItems.Repeat { min = 0; max = Some 1; separator = None; children }
let alt values =
  CompletionItems.Alternative { children = List.map values ~f:lit }

let%test_unit "attribute snippets are not period terminated" =
  [%test_eq: string]
    (CompletionItems.attribute_syntax_list_to_snippet [lit "local"])
    "local"

let%test_unit "attribute snippets drop argument list when all arguments are optional" =
  [%test_eq: string]
    (CompletionItems.attribute_syntax_list_to_snippet [
      lit "deprecated"; lit "(";
      opt [lit "since"; lit "="; ref_ "string"; lit ","];
      opt [lit "note"; lit "="; ref_ "string"; lit ","];
      opt [lit "use"; lit "="; ref_ "qualid"];
      lit ")";
    ])
    "deprecated"

let%test_unit "attribute snippets keep parenthesized arguments tight" =
  [%test_eq: string]
    (CompletionItems.attribute_syntax_list_to_snippet [
      lit "warn"; lit "("; lit "note"; lit "="; ref_ "string"; lit ",";
      opt [lit "cats"; lit "="; ref_ "string"];
      lit ")";
    ])
    "warn(note = ${1:string})"

let tokens_of_text text =
  let n = String.length text in
  let is_ident c =
    match c with
    | 'a'..'z' | 'A'..'Z' | '0'..'9' | '_' | '\'' -> true
    | _ -> false
  in
  let rec loop i acc =
    if i >= n then List.rev acc
    else match text.[i] with
      | ' ' | '\t' | '\n' | '\r' -> loop (i + 1) acc
      | '"' ->
        let j = ref (i + 1) in
        while !j < n && not (Char.equal text.[!j] '"') do j := !j + 1 done;
        let stop = Int.min n (!j + 1) in
        let content = String.sub text ~pos:(i + 1) ~len:(!j - i - 1) in
        loop stop ((Loc.make_loc (i, stop), Tok.STRING content) :: acc)
      | '#' when i + 1 < n && Char.equal text.[i + 1] '[' ->
        loop (i + 2) ((Loc.make_loc (i, i + 2), Tok.KEYWORD "#[") :: acc)
      | c when is_ident c ->
        let j = ref i in
        while !j < n && is_ident text.[!j] do j := !j + 1 done;
        loop !j
          ((Loc.make_loc (i, !j), Tok.KEYWORD (String.sub text ~pos:i ~len:(!j - i))) :: acc)
      | c ->
        loop (i + 1) ((Loc.make_loc (i, i + 1), Tok.KEYWORD (String.make 1 c)) :: acc)
  in
  loop 0 []

let%test_unit "builtin lookup finds a command by its word" =
  match CompletionItems.builtin_item_at ~tokens:(tokens_of_text "Check nat.") ~loc:5 with
  | Some item -> [%test_eq: string] item.label "Check"
  | None -> failwith "expected Check"

let%test_unit "builtin lookup finds a multi-word command" =
  match CompletionItems.builtin_item_at ~tokens:(tokens_of_text "Extraction Language OCaml.") ~loc:15 with
  | Some item -> [%test_eq: string] item.label "Extraction Language"
  | None -> failwith "expected Extraction Language"

let%test_unit "builtin lookup does not match inside an identifier" =
  let item = CompletionItems.builtin_item_at ~tokens:(tokens_of_text "MyCheck x.") ~loc:7 in
  [%test_eq: bool] (Option.is_none item) true

let%test_unit "builtin hover markdown includes header and docs link" =
  match CompletionItems.builtin_item_at ~tokens:(tokens_of_text "Check nat.") ~loc:5 with
  | None -> failwith "expected Check"
  | Some item ->
    let md = CompletionItems.builtin_hover_markdown item in
    [%test_eq: bool] (String.is_substring md ~substring:"**Command** `Check`") true;
    [%test_eq: bool] (String.is_substring md ~substring:"documentation_url") false

let%test_unit "builtin lookup finds a tactic" =
  match CompletionItems.builtin_item_at ~tokens:(tokens_of_text "Proof. now exact I. Qed.") ~loc:10 with
  | Some item ->
    [%test_eq: string] item.label "now";
    [%test_eq: string] (CompletionItems.builtin_kind_name item.kind) "Tactic"
  | None -> failwith "expected now"

let%test_unit "builtin lookup prefers a plain tactic over its ssreflect variant" =
  match CompletionItems.builtin_item_at ~tokens:(tokens_of_text "exact I.") ~loc:3 with
  | Some item -> [%test_eq: string] item.label "exact"
  | None -> failwith "expected exact"

let%test_unit "builtin lookup finds an attribute" =
  match CompletionItems.builtin_item_at ~tokens:(tokens_of_text "#[deprecated] Definition x := 1.") ~loc:8 with
  | Some item ->
    [%test_eq: string] item.label "deprecated";
    [%test_eq: string] (CompletionItems.builtin_kind_name item.kind) "Attribute"
  | None -> failwith "expected deprecated"

let%test_unit "builtin lookup finds an extended Set command" =
  match CompletionItems.builtin_item_at ~tokens:(tokens_of_text "Set Warnings \"-foo\".") ~loc:8 with
  | Some item -> [%test_eq: string] item.label "Set Warnings"
  | None -> failwith "expected Set Warnings"

let%test_unit "builtin lookup prefers a multi-word command over a word inside it" =
  match CompletionItems.builtin_item_at ~tokens:(tokens_of_text "Set Default Proof Mode \"Classic\".") ~loc:14 with
  | Some item -> [%test_eq: string] item.label "Set Default Proof Mode"
  | None -> failwith "expected Set Default Proof Mode"
