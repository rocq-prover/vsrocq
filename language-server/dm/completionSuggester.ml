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
open Protocol

[%%if rocq = "8.18" || rocq = "8.19" || rocq = "8.20" || rocq = "9.0" || rocq = "9.1" || rocq = "9.2"]
module CompactedDecl = Context.Compacted.Declaration
[%%else]
module CompactedDecl = Ppconstr.CompactedDecl
[%%endif]
open Printer
open EConstr
open Names
open Utilities

let log = Log.mk_log "completionSuggester"

module TypeCompare = struct
  type t = types
  let compare = compare
end

let takeSkip n l =
  let rec sub_list n accu l =
    match l with
    | [] -> accu, []
    | hd :: tl ->
      if n = 0 then accu, tl
      else sub_list (n - 1) (hd :: accu) tl
  in
  let take, skip = sub_list n [] l in
  List.rev (take), skip


module Atomics = Set.Make(TypeCompare)

module HypothesisMap = Map.Make (struct type t = Id.t let compare = compare end)

let mk_hyp d l =
  let typ = match d with
  | CompactedDecl.LocalAssum (_, typ) -> typ
  | CompactedDecl.LocalDef (_,_,typ) -> typ
  in
  let ids' = ProofState.get_ids d in
  let m = List.fold_right (fun id acc -> HypothesisMap.add id typ acc) ids' l in
  m

let get_hyps env sigma goal =
    let EvarInfo evi = Evd.find sigma goal in
    let env = Evd.evar_filtered_env env evi in
    let hyps =
      List.fold_right mk_hyp
        (ProofState.compact sigma env)
        HypothesisMap.empty
    in
    hyps

let type_kind_opt sigma t = try Some (kind_of_type sigma t) with _ -> None

[%%if rocq = "8.18" || rocq = "8.19"]
let type_size sigma t : int =
  let rec aux u =
    match kind sigma u with
    | Sort _ -> 1
    | Cast (c,_,t) -> aux c + aux t
    | Prod (_,t,c) -> aux t + aux c
    | LetIn (_,b,t,c) -> aux b + aux t + aux c
    | App (c,l) -> Array.map aux l |> Array.fold_left (+) (aux c)
    | Rel _ -> 1
    | (Meta _ | Var _ | Evar _ | Const _
    | Proj _ | Case _ | Fix _ | CoFix _ | Ind _) -> 1
    | (Lambda _ | Construct _ | Array _ | Int _ | Float _) -> 1
  in
  aux t
[%%else]
let type_size sigma t : int =
  let rec aux u =
    match kind sigma u with
    | Sort _ -> 1
    | Cast (c,_,t) -> aux c + aux t
    | Prod (_,t,c) -> aux t + aux c
    | LetIn (_,b,t,c) -> aux b + aux t + aux c
    | App (c,l) -> Array.map aux l |> Array.fold_left (+) (aux c)
    | Rel _ -> 1
    | (Meta _ | Var _ | Evar _ | Const _
    | Proj _ | Case _ | Fix _ | CoFix _ | Ind _) -> 1
    | (Lambda _ | Construct _ | Array _ | Int _ | Float _ | String _) -> 1
  in
  aux t
[%%endif]

module TypeIntersection = struct
  let atomic_types sigma t: Atomics.t =
    let rec aux t : types list =
      match (type_kind_opt sigma t) with
      | Some SortType _ -> [] (* Might be possible to get atomics from also *)
      | Some CastType (tt, t) -> aux tt @ aux t
      | Some ProdType (_, t1, t2) -> aux t1 @ aux t2
      | Some LetInType _ -> []
      | Some AtomicType (t, ta) ->
        t :: (Array.map aux ta |> Array.to_list |> List.flatten);
      | None -> [] (* Lol :) *)
      in
    aux t |>
    Atomics.of_list

  let compare_atomics (goal : Atomics.t) (a1, _ : Atomics.t * _) (a2, _ : Atomics.t * _) : int =
    match (Atomics.inter a1 goal, Atomics.inter a2 goal) with
    | r1, r2 when Atomics.cardinal r1 = Atomics.cardinal r2 ->
      (* If the size is equal, priotize the one with fewest types *)
      compare (Atomics.cardinal a1) (Atomics.cardinal a2)
    | r1, r2 ->
      (* Return the set with largest overlap, so we sort in increasing order swap the arguments *)
      compare (Atomics.cardinal r2) (Atomics.cardinal r1)

  let split_types sigma c =
    let (list, other_c) = decompose_prod sigma c in
    list
    |> List.map snd
    |> List.cons other_c
    |> List.map (fun typ -> atomic_types sigma typ)
    |> List.fold_left (fun (acc, result) item -> (Atomics.union acc item, Atomics.union acc item :: result)) (Atomics.empty, [])
    |> snd

  let best_subtype sigma goal c =
    c |> split_types sigma |> List.map (fun a -> (a, a)) |> List.stable_sort (compare_atomics goal) |> List.hd |> fst

  let rank (goal : Evd.econstr) sigma _ (lemmas : CompletionItems.completion_item_lib list) : CompletionItems.completion_item_lib list =
    (*Split type intersection: Split the lemmas by implications, compare the suffix to the goal, pick best match*)
    let goal = atomic_types sigma goal in
    let lemmaTypes = List.map (fun (l : CompletionItems.completion_item_lib) ->
      let best = best_subtype sigma goal (of_constr l.typ) in
      (best, l)
    ) lemmas in
    List.stable_sort (compare_atomics goal) lemmaTypes |>
    List.map snd
end

type bruijn_level = int

module Structured = struct
  type unifier =
    | SortUniType of ESorts.t * bruijn_level
    | AtomicUniType of types * unifier array

  (* map from bruijn_level to unifier *)
  module UM = Map.Make(struct type t = bruijn_level let compare = compare end)

  (* This is extremely slow, we should not convert it to a list. *)
  let filter_options a =
    a |> Array.to_list |> Option.List.flatten |> Array.of_list

  let unifier_kind sigma (hyps : types HypothesisMap.t) (t : types) : unifier option =
    let rec aux bruijn t = match kind sigma t with
      | Sort s -> SortUniType (s, List.length bruijn) |> Option.make
      | Cast (c,_,_) -> aux bruijn c
      | Prod (_,t,c) -> aux (aux bruijn t :: bruijn) c (* Possibly the index should be assigned here instead and be a thing for both types. *)
      | LetIn (_,_,t,c) -> aux (aux bruijn t :: bruijn) c
      | App (c,l) ->
        let l' = Array.map (aux bruijn) l in
        AtomicUniType (c, filter_options l') |> Option.make
      | Rel i -> List.nth bruijn (i-1)
      | Var v when HypothesisMap.mem v hyps -> aux bruijn (HypothesisMap.find v hyps)
      | (Meta _ | Var _ | Evar _ | Const _
      | Proj _ | Case _ | Fix _ | CoFix _ | Ind _)
        -> AtomicUniType (t,[||]) |> Option.make
      | (Lambda _ | Construct _ | _ ) -> None
    in
    aux [] t

  let rec matches evd (u1: unifier) (u2: unifier) =
    match (u1, u2) with
    | SortUniType (s1, _), SortUniType (s2, _) ->
      ESorts.equal evd s1 s2
    | SortUniType _, _ -> false
    | _, SortUniType _ -> false (* TODO: Maybe add to UM? Maybe not? The UM is not the goal. *)
    | AtomicUniType (t1, ua1), AtomicUniType (t2, ua2) ->
      let c = EConstr.compare_constr evd (EConstr.eq_constr evd) t1 t2 in
      if c then
        let rec aux ua1 ua2 =
          match (ua1, ua2) with
          | [], [] -> true
          | [], _ | _, [] -> false
          | u1 :: ua1, u2 :: ua2 ->
            let c = matches evd u1 u2 in
            if c then aux ua1 ua2 else false
        in
        aux (Array.to_list ua1) (Array.to_list ua2)
      else false

  let score_unifier atomic_factor evd (goal : unifier) (u : unifier) : float =
    let rec aux (um : unifier UM.t) g u  : (float * unifier UM.t) =
    match (g, u) with
      | SortUniType (s1, _), SortUniType (s2, _) -> if ESorts.equal evd s1 s2 then (1., um) else (0., um)
      (* We might want to check if the t in AtomicUniType actually belongs in the sort*)
      | SortUniType _, _ -> (0., um) (* If the goal has a sort then it has to match *)
      | AtomicUniType (_, _), SortUniType (s, i) ->
        if UM.mem i um then
          let u = UM.find i um in
          matches evd u (SortUniType (s, i)) |> Bool.to_float |> fun x -> (x, um)
        else (1., UM.add i u um)
      | AtomicUniType (t1, ua1), AtomicUniType (t2, ua2) ->
        let c = EConstr.compare_constr evd (EConstr.eq_constr evd) t1 t2 |> Bool.to_float |> (Float.mul atomic_factor) in
        let c =
          if isVar evd t1 && isVar evd t2 then
            Float.mul c 2.0
          else c in
        if Array.length ua1 <> Array.length ua2 then (c, um)
        else
          let (score, um) = Array.fold_left (fun (acc, um) (u1, u2) ->
            let (s, um) = aux um u1 u2 in
            (Float.add acc s, um)
          ) (c, um) (Array.combine ua1 ua2) in
          (score, um)
    in
    aux UM.empty goal u |> fst

  let unpack_unifier u : unifier list =
    let res = ref [] in
    let rec aux u = match u with
      | SortUniType (_, _) -> ();
      | AtomicUniType (_, ua) ->
        res := u :: !res;
        Array.iter aux ua
    in
    aux u;
    !res

  let rec size_unifier u = match u with
    | SortUniType (_, _) -> 1l
    | AtomicUniType (_, ua) -> Array.fold_left (fun acc u -> Int32.add acc (size_unifier u)) 1l ua

  (* A Lower score is better as we are sorting in ascending order *)

  let rank (options: Settings.Completion.t) (goal, goal_evar) sigma env lemmas : CompletionItems.completion_item_lib list =
    let size_impact = options.sizeFactor in
    let atomic_factor = options.atomicFactor in
    let finalScore score size = Float.sub size (Float.mul score size_impact) in
    let hyps = get_hyps env sigma goal_evar in
    match (unifier_kind sigma hyps goal, unifier_kind sigma HypothesisMap.empty goal) with
    | None, _ | _, None -> lemmas
    | Some goalUnf, Some goalUnfNoHypothesisSub ->
      let lemmaUnfs = List.map (fun (l : CompletionItems.completion_item_lib) ->
        match (unifier_kind sigma HypothesisMap.empty (of_constr l.typ)) with
        | None -> ((Float.min_float), l)
        | Some unf ->
          let scores = List.map (score_unifier atomic_factor sigma goalUnf) (unpack_unifier unf) in
          let scores = scores @ (List.map (score_unifier atomic_factor sigma goalUnfNoHypothesisSub) (unpack_unifier unf)) in
          let size = size_unifier unf |> Int32.to_float in
          let maxScore = List.fold_left Float.max 0. scores in
          let final = finalScore maxScore size in
          l.debug_info <- (Printf.sprintf "Score: %f, Size: %f, Final Score: %f" maxScore size final);
          (final, l)
      ) lemmas in
      let sorted = List.stable_sort (fun (x, _) (y, _) -> Float.compare x y) lemmaUnfs in
      List.map snd sorted
end
module SelectiveUnification = struct
  let rankByUnifiability (goal : Evd.econstr) sigma env (lemmas : CompletionItems.completion_item_lib list) : CompletionItems.completion_item_lib list =
    let goal_size = type_size sigma goal in
    let worst_value = 1000 in (* the worst value we expect to assign. This value is mostly arbitrary*)
    let make_sortable (lemma : CompletionItems.completion_item_lib) =
      let flags = Evarconv.default_flags_of TransparentState.full in
      let rec aux (iterations: int) (typ : types) : (CompletionItems.completion_item_lib * int)=
        if type_size sigma typ + goal_size > 500 then (lemma, worst_value) (*The number 500 is an arbitrary limit on how big lemmas we are willing to look at*)
        else
        let res = Evarconv.evar_conv_x flags env sigma Conversion.CONV goal typ in
        match res with
        | Success _ ->
          ({lemma with completes = if iterations = 0 then Some Fully else Some Partially}, iterations)
        | UnifFailure (_, _) ->
          match kind sigma typ with
          | Prod (_,_,c) -> aux (iterations + 1) c
          | Cast (c,_,_) -> aux iterations c
          | _            -> ({lemma with completes = Some No_completion}, worst_value)
        in
      try
        aux 0 (of_constr lemma.typ)
      with e ->
        log.debug (fun () -> Printf.sprintf "cannot unify lemma %s with the goal, ranking it last: %s" (Pp.string_of_ppcmds (pr_global lemma.ref)) (Printexc.to_string e));
        ({lemma with completes = Some No_completion}, worst_value)
     in
    lemmas
    |> List.map make_sortable
    |> List.stable_sort (fun a b -> compare (snd a) (snd b))
    |> List.map fst

  let selectiveRank (options: Settings.Completion.t) (goal : Evd.econstr) sigma env (lemmas : CompletionItems.completion_item_lib list) : CompletionItems.completion_item_lib list =
    try
      let take, skip = takeSkip options.unificationLimit lemmas in
      List.append (rankByUnifiability goal sigma env take) skip
    with e ->
      log.error (fun () -> Printf.sprintf "cannot rank lemmas by unification, keeping the previous order: %s" (Printexc.to_string e));
      lemmas

  let rank = selectiveRank
end

let rank_choices (options: Settings.Completion.t) (goal, goal_evar) sigma env lemmas =
  let open Settings.Completion.RankingAlgoritm in
  match options.algorithm with
  | SplitTypeIntersection -> TypeIntersection.rank goal sigma env lemmas
  | StructuredSplitUnification -> SelectiveUnification.rank options goal sigma env (Structured.rank options (goal, goal_evar) sigma env lemmas)

let get_goal_type_opt env Proof.{ goals; sigma; _ } =
  List.nth_opt goals 0
  |> Option.map (fun goal ->
    let evi = Evd.find_undefined sigma goal in
    let env = Evd.evar_filtered_env env evi in
    Evd.evar_concl evi, sigma, env, goal
    )

let get_completion_lib_items env proof lemmas options =
  try
    match get_goal_type_opt env proof with
    | None -> lemmas
    | Some (goal, sigma, env, goal_evar) ->
        rank_choices options (goal, goal_evar) sigma env lemmas
  with e ->
    log.error (fun () -> Printf.sprintf "ranking lemmas failed, showing them unranked: %s" (Printexc.to_string e));
    lemmas

[%%if rocq = "8.18"]
let generic_search e s f = Search.generic_search e (fun r k e c -> f r k e s c)
[%%else]
let generic_search = Search.generic_search
[%%endif]
let get_lemmas sigma env =
  let open CompletionItems in
  let results = ref [] in
  let display ref _kind env sigma c =
    results := mk_completion_item_lib sigma ref env c :: results.contents;
  in
  generic_search env sigma display;
  results.contents

let builtin_vernacs = lazy (
  let open CompletionItems in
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
  in
  let builtin_trim_option_value (b: builtin_item): builtin_item =
    {b with raw = {b.raw with syntax = trim_option_value b.raw.syntax}}
  in
  let commands = BuiltinIndices.v.commands in
  let opts_no_val = List.map builtin_trim_option_value BuiltinIndices.v.options in
  let tbls_no_val = List.map builtin_trim_option_value BuiltinIndices.v.tables in
  let extend (prefix: string) (b: builtin_item) : builtin_item =
    promote_builtin_raw
      {b.raw with syntax = (Literal {value = prefix; subscript = None}) :: b.raw.syntax}
      (prefix ^ " " ^ b.label) b.kind
  in
  (* enhance flags/options with a "Set" command *)
  let sets = List.map (extend "Set") (BuiltinIndices.v.flags @ BuiltinIndices.v.options) in
  (* enhance flags/options with an "Unset" command *)
  let unsets = List.map (extend "Unset") (BuiltinIndices.v.flags @ opts_no_val) in
  (* enhance tables with an "Add" command *)
  let adds = List.map (extend "Add") BuiltinIndices.v.tables in
  (* enhance tables with a "Remove" command *)
  let removes = List.map (extend "Remove") BuiltinIndices.v.tables in
  (* enhance flags/options/tables with a "Test" command *)
  let tests = List.map (extend "Test") (BuiltinIndices.v.flags @ opts_no_val @ tbls_no_val) in
  (* enhance tables with a "Print Table" command *)
  let print_tables = List.map (extend "Print Table") tbls_no_val in
  (* enhance attributes with an "Attributes" command *)
  let attribute_commands =
    List.map (fun b ->
      let b = extend "Attributes" b in
      { b with snippet = b.snippet ^ "." }
    ) BuiltinIndices.v.attributes
  in
  List.map (fun b -> Builtin b) (commands @ sets @ unsets @ adds @ removes @ tests @ print_tables @ attribute_commands)
)

let builtin_tactics = lazy (
  List.map (fun b -> CompletionItems.Builtin b) CompletionItems.BuiltinIndices.v.tactics
)

let is_in_ltac1_proof_mode (vs: Vernacstate.t) =
  match vs.interp.lemmas with
  | None -> false
  | Some _ ->
    Vernacstate.unfreeze_full_state vs;
    Pvernac.proof_mode_to_string (Synterp.get_default_proof_mode ()) = "Classic"

let is_in_attributes document loc =
  match Document.find_sentence document loc with
  | None -> false
  | Some sentence ->
    let rec scan in_attr parens = function
      | [] -> in_attr && parens = 0
      | (Loc.{ bp; ep }, tok) :: rest ->
        if ep <= loc then
          match tok with
          | Tok.KEYWORD "#[" -> scan true 0 rest
          | Tok.KEYWORD "]" when in_attr -> scan false parens rest
          (* We do not want to give completions inside attribute parameters, like warn()` *)
          | Tok.KEYWORD "(" when in_attr -> scan in_attr (parens + 1) rest
          | Tok.KEYWORD ")" when in_attr -> scan in_attr (max 0 (parens - 1)) rest
          | _ -> scan in_attr parens rest
        else if bp < loc then
          (* The cursor sits strictly inside this token. Completing an attribute
             name is valid only while typing an identifier, not inside a string
             or punctuation. *)
          (match tok with
           | Tok.IDENT _ | Tok.FIELD _ -> in_attr && parens = 0
           | _ -> false)
        else
          (* The cursor is before (or at the start of) this token. *)
          in_attr && parens = 0
    in
    scan false 0 sentence.ast.tokens

let get_completions doc pos (options : Settings.Completion.t) vs =
  let loc = RawDocument.loc_of_position (Document.raw_document doc) pos in
  if is_in_attributes doc loc then
    List.map (fun b -> CompletionItems.Builtin b) CompletionItems.BuiltinIndices.v.attributes
  else begin
    let lib_items =
      if not options.enable then []
      else begin
        Vernacstate.unfreeze_full_state vs;
        match vs.interp.lemmas with
        | None -> []
        | Some lemmas ->
          let proof = Proof.data (lemmas |> Vernacstate.LemmaStack.with_top ~f:Declare.Proof.get) in
          let env = Global.env () in
          let sigma = proof.sigma in
          let lemmas = get_lemmas sigma env in
          List.map (fun item -> CompletionItems.Library item) (get_completion_lib_items env proof lemmas options)
      end
    in
    let tactics = if is_in_ltac1_proof_mode vs then Lazy.force builtin_tactics else [] in
    tactics @ (Lazy.force builtin_vernacs) @ lib_items
  end
