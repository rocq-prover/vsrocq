(* Prints every builtin completion snippet produced by the server. *)

let () =
  let open Dm.CompletionItems in
  let rec drop_while p = function
    | x :: xs when p x -> drop_while p xs
    | xs -> xs
  in
  (* Same as the [trim_option_value] in completionSuggester.builtin_vernacs. *)
  let trim_option_value (s: builtin_syntax list): builtin_syntax list =
    match List.rev s with
    | [] -> []
    | Literal {value = "\""; _} :: tl ->
      let tl = drop_while (function Literal {value = "\""; _} -> false | _ -> true) tl in
      List.rev (match tl with [] -> [] | _ :: rest -> rest)
    | Literal {value = _; _} :: _ -> s
    | _ :: tl -> List.rev tl
  in
  let builtin_trim_option_value (b: builtin_item): builtin_item =
    {b with raw = {b.raw with syntax = trim_option_value b.raw.syntax}}
  in
  let extend (prefix: string) (b: builtin_item) : builtin_item =
    promote_builtin_raw
      {b.raw with syntax = (Literal {value = prefix; subscript = None}) :: b.raw.syntax}
      (prefix ^ " " ^ b.label) b.kind
  in
  let v = BuiltinIndices.v in
  let opts_no_val = List.map builtin_trim_option_value v.options in
  let tbls_no_val = List.map builtin_trim_option_value v.tables in
  let sets = List.map (extend "Set") (v.flags @ v.options) in
  let unsets = List.map (extend "Unset") (v.flags @ opts_no_val) in
  let adds = List.map (extend "Add") v.tables in
  let removes = List.map (extend "Remove") v.tables in
  let tests = List.map (extend "Test") (v.flags @ opts_no_val @ tbls_no_val) in
  let print_tables = List.map (extend "Print Table") tbls_no_val in
  let attribute_commands =
    List.map (fun b ->
      let b = extend "Attributes" b in
      { b with snippet = b.snippet ^ "." }
    ) v.attributes
  in
  let print_section name items =
    Printf.printf "\n==== %s (%d) ====\n" name (List.length items);
    List.iter (fun (b: builtin_item) ->
      Printf.printf "%-45S | %s\n" b.label b.snippet
    ) items
  in
  print_section "commands" v.commands;
  print_section "flags" v.flags;
  print_section "options" v.options;
  print_section "tables" v.tables;
  print_section "attributes" v.attributes;
  print_section "tactics" v.tactics;
  print_section "Set (flags+options)" sets;
  print_section "Unset (flags+opts_no_val)" unsets;
  print_section "Add (tables)" adds;
  print_section "Remove (tables)" removes;
  print_section "Test (flags+opts_no_val+tbls_no_val)" tests;
  print_section "Print Table (tbls_no_val)" print_tables;
  print_section "Attributes command" attribute_commands
