open Base
open Dm
open CompletionItems

let lit value = Literal { value; subscript = None }
let ref_ value = Reference { value; subscript = None }
let opt children = Repeat { min = 0; max = Some 1; separator = None; children }
let alt values = Alternative { children = List.map values ~f:lit }

let%test_unit "tokens are joined with spaces" =
  let syntax = [ lit "Set"; lit "Debug" ] in
  [%test_eq: string] (builtin_syntax_list_to_snippet syntax) "Set Debug."

let%test_unit "quoted argument is not padded" =
  let syntax =
    [ lit "Set"; lit "Debug"; lit "\""; ref_ "ident"; lit "\"" ]
  in
  [%test_eq: string] (builtin_syntax_list_to_snippet syntax) "Set Debug \"${1:ident}\"."

let%test_unit "quoted repeat is not padded" =
  let syntax =
    [ lit "Warnings"; lit "\"";
      Repeat { min = 1; max = None; separator = Some ",";
               children = [ ref_ "ident" ] };
      lit "\"" ]
  in
  [%test_eq: string] (builtin_syntax_list_to_snippet syntax) "Warnings \"${1:ident}\"."

let%test_unit "multiple quoted groups are separated" =
  let syntax =
    [ lit "A"; lit "\""; ref_ "x"; lit "\""; lit "B" ]
  in
  [%test_eq: string] (builtin_syntax_list_to_snippet syntax) "A \"${1:x}\" B."

let%test_unit "optional empty step adds no trailing space" =
  let syntax =
    [ lit "Print";
      Repeat { min = 0; max = Some 1; separator = None; children = [ lit "Term" ] };
      ref_ "reference" ]
  in
  [%test_eq: string] (builtin_syntax_list_to_snippet syntax) "Print ${1:reference}."

let%test_unit "optional child inside repeat adds no double space" =
  let syntax =
    [ lit "Debug"; lit "\"";
      Repeat { min = 1; max = None; separator = Some ",";
               children = [
                   Repeat { min = 0; max = Some 1; separator = None; children = [ lit "-" ] };
                   ref_ "ident" ] };
      lit "\"" ]
  in
  [%test_eq: string] (builtin_syntax_list_to_snippet syntax) "Debug \"${1:ident}\"."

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
