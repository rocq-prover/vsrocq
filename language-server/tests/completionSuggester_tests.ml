open Base
open Dm
open Common

let cursor = "▮"

let cursor_text_and_pos text =
  let index = String.substr_index_exn text ~pattern:cursor in
  let text =
    String.sub text ~pos:0 ~len:index
    ^ String.sub text ~pos:(index + String.length cursor)
        ~len:(String.length text - index - String.length cursor)
  in
  let pos = RawDocument.position_of_loc (RawDocument.create text) index in
  text, pos

let doc_of text =
  dm_init_and_parse_test_doc ~text ()

let in_attributes text =
  let text, pos = cursor_text_and_pos text in
  let doc = DocumentManager.Internal.document (doc_of text) in
  let loc = RawDocument.loc_of_position (Document.raw_document doc) pos in
  CompletionSuggester.is_in_attributes doc loc

let%test_unit "completion inside unclosed attribute list is attribute completion" =
  [%test_eq: bool] (in_attributes "#[rev▮") true

let%test_unit "completion after attribute bracket is attribute completion" =
  [%test_eq: bool] (in_attributes "#[▮") true

let%test_unit "completion inside attribute list before closing bracket" =
  [%test_eq: bool] (in_attributes "#[local, rev▮]") true

let%test_unit "completion in attribute argument is not attribute completion" =
  [%test_eq: bool] (in_attributes "#[warn(note▮ = \"x\")]") false

let%test_unit "completion after closed attribute list is normal completion" =
  [%test_eq: bool] (in_attributes "#[local] Definition▮ x := 1.") false

let%test_unit "completion inside attribute bracket string is not attribute completion" =
  [%test_eq: bool] (in_attributes "#[using=\"x▮\"]") false

let%test_unit "attribute bracket inside comment does not trigger" =
  [%test_eq: bool] (in_attributes "(* #[rev▮ *) Definition x := 1.") false

let%test_unit "attribute bracket inside string does not trigger" =
  [%test_eq: bool] (in_attributes "Definition s := \"#[rev▮\".") false

let%test_unit "completion on constructor attribute is attribute completion" =
  [%test_eq: bool] (in_attributes "Inductive foo := | #[canonical▮] bar : nat.") true

let%test_unit "completion on record field attribute is attribute completion" =
  [%test_eq: bool] (in_attributes "Record r := { #[canonical▮] f : nat }.") true

let completions text =
  let text, pos = cursor_text_and_pos text in
  let st, init_events = em_init_test_doc ~text in
  let st = handle_dm_events Sel.Todo.(add init_events (DocumentManager.interpret_to_end ())) st in
  DocumentManager.get_completions st pos

let has_a_tactic_item items =
  List.exists items ~f:(function
    | CompletionItems.Builtin { kind = CompletionItems.Tactic; _ } -> true
    | _ -> false)

let%test_unit "no tactics outside of a proof" =
  let items = completions "Definition x := 1. ▮" in
  [%test_eq: bool] (has_a_tactic_item items) false

let%test_unit "no tactics in a non-ltac1 proof mode" =
  let items = completions "Set Default Proof Mode \"Noedit\". Lemma x : True. Proof. ▮" in
  [%test_eq: bool] (has_a_tactic_item items) false

let%test_unit "tactics in ltac1 proof mode" =
  let items = completions "Set Default Proof Mode \"Classic\". Lemma x : True. Proof. ▮" in
  [%test_eq: bool] (has_a_tactic_item items) true
