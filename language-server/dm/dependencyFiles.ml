(* Fingerprints are taken before Rocq reads the file, rather than after the
   document has parsed: Dune may replace the artifact while we are checking. *)
type fingerprint = Missing | Present of int * int * int64 * float * float

let fingerprint path =
  try
    let s = Unix.LargeFile.stat path in
    if s.st_kind = Unix.S_REG then
      Some (Present (s.st_dev, s.st_ino, s.st_size, s.st_mtime, s.st_ctime))
    else Some Missing
  with
  | Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) -> Some Missing
  | Unix.Unix_error _ -> None

module Paths = Map.Make (String)
type t = fingerprint Paths.t

let empty = Paths.empty
let is_empty = Paths.is_empty
let equal = Paths.equal ( = )
let bindings = Paths.bindings
let union older newer = Paths.union (fun _ first _ -> Some first) older newer

[%%if rocq = "9.3"]
let add_file path files =
  if not (Filename.check_suffix path ".vo") || Paths.mem path files then files
  else
    match fingerprint path with
    | Some stamp -> Paths.add path stamp files
    | None -> files

let capture ~doc_id files ast f =
  match ast.CAst.v.Vernacexpr.expr with
  | Vernacexpr.VernacSynterp (Vernacexpr.VernacRequire _) ->
    let feeder = Feedback.add_feeder (fun feedback ->
        match feedback.Feedback.contents with
        | Feedback.FileDependency (Some path, _) when feedback.doc_id = doc_id ->
          files := add_file path !files
        | _ -> ()) in
    Fun.protect ~finally:(fun () -> Feedback.del_feeder feeder) f
  | _ -> f ()

let add_missing_import exn files =
  let open Names in
  match exn with
  | Synterp.NotFoundLibrary (root, qid)
  | Synterp.UnmappedLibrary (root, qid) ->
    let dir, base = Libnames.repr_qualid qid in
    let absolute = match root with
      | None -> dir
      | Some root -> Libnames.append_dirpath root dir
    in
    let candidates = Loadpath.find_with_logical_path absolute in
    (* An explicit [From] can also select a unique subdirectory of that
       prefix. Without [From] we only track an exact logical mapping. *)
    let candidates = match candidates, root with
      | [], Some root ->
        List.filter (fun path ->
            let logical = Loadpath.logical path in
            Libnames.is_dirpath_prefix_of root logical &&
            Libnames.is_dirpath_suffix_of dir (Libnames.drop_dirpath_prefix root logical))
          (Loadpath.get_load_paths ())
      | _ -> candidates
    in
    begin match candidates with
    | [candidate] ->
      let path = Filename.concat (Loadpath.physical candidate) (Id.to_string base ^ ".vo") in
      (* Resolution has just failed, so remember it as missing even if the
         build publishes the file in between resolution and this callback. *)
      Paths.add path Missing files
    | _ -> files
    end
  | _ -> files
[%%else]
let capture ~doc_id:_ _ _ f = f ()
let add_missing_import _ files = files
[%%endif]
