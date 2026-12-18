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
