(** On-disk .vo dependencies of one document or sentence. *)
type t
type fingerprint

val empty : t
val is_empty : t -> bool
val equal : t -> t -> bool
val bindings : t -> (string * fingerprint) list
val union : t -> t -> t
(** Prefer the left-hand fingerprint for paths present in both sets. *)

val fingerprint : string -> fingerprint option
(** [None] indicates a filesystem error other than absence. *)

val capture : doc_id:Types.document_id -> t ref -> Vernacexpr.vernac_control -> (unit -> 'a) -> 'a
(** Collect dependencies reported while Rocq parses a sentence. *)

val add_missing_import : exn -> t -> t
(** Record a missing .vo when the current Rocq load path identifies it. *)
