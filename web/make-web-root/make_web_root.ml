(* Make a trimmed copy of an opam switch, to be served as static files
   (e.g. GitHub Pages) to the web language server (lazyfs.js, worker.js).

   It keeps what the wasm language server reads at run time:
   - the .vo files of Rocq's coqlib (Corelib and user-contrib), and Rocq's
     revision file;
   - findlib.conf, the META files and the bytecode (.cma, .cmo) of the
     plugins used by these libraries (Declare ML Module in their .v files)
     and of the findlib packages they require;
   - the wasm language server (vsrocq-language-server-web) and rocq-web.

   It writes manifest.json at the root of the output:
     prefix      the prefix of the switch: the files are mounted there, so
                 that the absolute paths compiled in the programs keep working
     files       the files, relative to the prefix: [size, md5] (of the
                 content the programs read), and [size, md5, compressed
                 size] for the files published compressed with gzip, at
                 their path followed by "z" (e.g. Foo.voz)
     gzip        the compression level, with --compress
     opaque_proofs_available
                 false if the opaque proofs were stripped from the .vo files
     server      the server (relative path), worker and lazyfs: the JS files
     rocq        the programs of rocq-web (rocq c, rocq dep), runner: their
                 JS glue
     args        the command line of the server
     prefetch    files to fetch before starting the server
     packages    the versions of the opam packages of the switch
     unloadable  the .vo and .cma files that cannot be loaded with 31-bit
                 integers (see check_int31), with the reason

   wasm_of_ocaml represents OCaml integers as 31-bit i31ref values. A file
   written by a native (63-bit) program that contains a larger integer, e.g.
   max_int in a .vo file or a large literal in the bytecode of a plugin,
   fails to load with "input_value: integer too large". Such files are
   reported, and --strict makes them an error.

   --strip-opaques replaces the table of opaque proofs of each .vo file
   (the "opaques" segment, the bodies of the constants ended by Qed) by a
   table of the same length with no proof. Rocq reads it only to print such
   a body or for Print Assumptions, which then reports the proofs it cannot
   read. The digest of a library, which the files requiring it check, is
   the one of the "library" segment, which does not change.

   If OUTDIR is a root already, it is updated: the files whose content and
   form (compressed or not, with the same level) did not change are not
   written again, and the files which are no longer in the root are
   removed. The content of a file is the one after --strip-opaques, which
   is redone, but not the 31-bit check, the result of which is kept.

   Everything is read from the switch at the prefix, which need not be the
   current one: its findlib.conf, Rocq's library (PREFIX/lib/coq, as rocq c
   finds it; --coqlib otherwise), the versions of the opam packages (its
   .opam-switch/switch-state). No other program is run: the files are
   compressed with zlib (camlzip).

   This tool must be built with the Rocq of the switch (it reads and writes
   .vo files with Rocq's ObjFile). *)

(* The packages of the programs, which this tool publishes (their directory
   in PREFIX/lib): the language server, and rocq c and rocq dep *)
let server_web_package = "vsrocq-language-server-web"
let rocq_web_package = "rocq-web"

let usage = "vsrocq-make-web-root [OPTIONS] OUTDIR"

(* files *)

let rec mkdir_p d =
  if not (Sys.file_exists d) then begin
    mkdir_p (Filename.dirname d);
    try Sys.mkdir d 0o755 with Sys_error _ when Sys.is_directory d -> ()
  end

let size f = (Unix.stat f).Unix.st_size
let size_opt f = match Unix.stat f with s -> Some s.Unix.st_size | exception Unix.Unix_error _ -> None

let remove_if_exists f = if Sys.file_exists f then Sys.remove f

(* remove the empty directories from d up to stop (excluded) *)
let rec prune d stop =
  if d <> stop && String.starts_with ~prefix:(stop ^ "/") d
     && Sys.file_exists d && Sys.readdir d = [||] then begin
    Sys.rmdir d; prune (Filename.dirname d) stop end

let read_file f = In_channel.with_open_bin f In_channel.input_all
let write_file f s = Out_channel.with_open_bin f (fun oc -> Out_channel.output_string oc s)

let copy_file src dst =
  In_channel.with_open_bin src (fun ic ->
    Out_channel.with_open_bin dst (fun oc ->
      let buf = Bytes.create 65536 in
      let rec loop () =
        let n = In_channel.input ic buf 0 65536 in
        if n > 0 then (Out_channel.output oc buf 0 n; loop ()) in
      loop ()))

(* the files under d whose name satisfies keep (like os.walk, symbolic links
   to directories are not followed) *)
let rec walk d keep acc =
  Array.fold_left (fun acc n ->
    let p = Filename.concat d n in
    match (Unix.lstat p).Unix.st_kind with
    | Unix.S_DIR -> walk p keep acc
    | _ when keep n -> p :: acc
    | _ -> acc) acc (Sys.readdir d)

let has_suffix s l = List.exists (fun x -> String.ends_with ~suffix:x s) l

(* OCaml's Marshal format (runtime/caml/intext.h) *)

(* the integers of wasm_of_ocaml have 31 bits: they are in
   [-int31, int31) *)
let int31 = 1 lsl (31 - 1)

exception Not_marshaled

(* the start and the end of the data of the marshaled value at pos in s.
   Marshal checks the magic number, and gives the total size, but not the
   length of the header: the data length is in the header, at offset 4 in
   the header of a value smaller than 4 GiB (the big header of the larger
   ones has it elsewhere, and its data does not end at the end given by
   Marshal, see large_ints_in_marshal) *)
let marshal_data s pos =
  match Marshal.total_size (Bytes.unsafe_of_string s) pos with
  | total ->
      let stop = pos + total in
      let len = Int32.to_int (String.get_int32_be s (pos + 4)) land 0xFFFFFFFF in
      stop - len, stop
  | exception (Failure _ | Invalid_argument _) -> raise Not_marshaled

(* Scan the marshaled value starting at pos; return (end, n) where n is the
   number of integers that do not fit in 31 bits *)
let large_ints_in_marshal s pos =
  let u8 p = Char.code s.[p] in
  let u32 p = Int32.to_int (String.get_int32_be s p) land 0xFFFFFFFF in
  let u64 p = Int64.to_int (String.get_int64_be s p) in
  let start, stop = marshal_data s pos in
  let pos = ref start and todo = ref 1 and n = ref 0 in
  let large v = if v < - int31 || v >= int31 then incr n in
  while !todo > 0 do
    decr todo;
    let c = u8 !pos in
    incr pos;
    let p = !pos in
    let skip k = pos := p + k in
    if c >= 0x80 then todo := !todo + ((c lsr 4) land 7)   (* small block *)
    else if c >= 0x40 then ()                               (* small int *)
    else if c >= 0x20 then skip (c land 0x1F)               (* small string *)
    else match c with
      | 0x00 | 0x04 -> skip 1                               (* int8, shared8 *)
      | 0x01 | 0x05 -> skip 2                               (* int16, shared16 *)
      | 0x02 -> large (Int32.to_int (String.get_int32_be s p)); skip 4
      | 0x03 -> large (Int64.to_int (String.get_int64_be s p)); skip 8
      | 0x06 -> skip 4                                      (* shared32 *)
      | 0x14 -> skip 8                                      (* shared64 *)
      | 0x08 -> todo := !todo + (u32 p lsr 10); skip 4      (* block32 *)
      | 0x13 -> todo := !todo + (u64 p lsr 10); skip 8      (* block64 *)
      | 0x09 -> skip (1 + u8 p)                             (* string8 *)
      | 0x0A -> skip (4 + u32 p)                            (* string32 *)
      | 0x15 -> skip (8 + u64 p)                            (* string64 *)
      | 0x0B | 0x0C -> skip 8                               (* double *)
      | 0x0D | 0x0E -> skip (1 + 8 * u8 p)                  (* double array8 *)
      | 0x07 | 0x0F -> skip (4 + 8 * u32 p)                 (* double array32 *)
      | 0x16 | 0x17 -> skip (8 + 8 * u64 p)                 (* double array64 *)
      | 0x12 | 0x18 | 0x19 ->                               (* custom blocks *)
          let e = String.index_from s p '\000' in
          let ident = String.sub s p (e - p) in
          let p = e + 1 in
          if c = 0x18 then pos := p + 12 + u64 (p + 4)      (* custom_len *)
          else begin match ident with
            | "_j" -> pos := p + 8                          (* Int64 *)
            | "_i" -> pos := p + 4                          (* Int32 *)
            | "_n" -> pos := p + 1 + (if u8 p = 1 then 4 else 8)  (* Nativeint *)
            | _ -> raise Not_marshaled
          end
      | _ -> raise Not_marshaled
  done;
  if !pos <> stop then raise Not_marshaled;
  !pos, !n

(* None if the marshaled data in the file (.vo segments, .cma descriptors
   and constants) only contains integers fitting in 31 bits, else the
   reason *)
let check_int31 path =
  let s = read_file path in
  (* the magic numbers of Marshal start with this byte *)
  let first = (Marshal.to_string () []).[0] in
  let rec loop pos n =
    match String.index_from_opt s pos first with
    | None -> n
    | Some start ->
        match large_ints_in_marshal s start with
        | pos, k -> loop pos (n + k)
        | exception (Not_marshaled | Invalid_argument _ | Not_found) -> loop (start + 1) n in
  match loop 0 0 with
  | 0 -> None
  | n -> Some (Printf.sprintf "%d integers do not fit in 31 bits" n)

(* .vo files *)

(* Copy the .vo file src to dst, replacing the table of opaque proofs by a
   table of the same length with no proof: its type is an option array
   (Opaques.opaque_disk), and None is what a delayed proof (-vos) looks
   like. The other segments are copied unchanged. ObjFile computes the hash
   of each segment, and writes the table of segments. *)
let strip_opaques ~src ~dst =
  let ih = ObjFile.open_in ~file:src in
  let segs = CString.Map.bindings (ObjFile.segments ih)
    |> List.sort (fun (_, a) (_, b) -> Int64.compare a.ObjFile.pos b.ObjFile.pos) in
  let oh = ObjFile.open_out ~file:dst in
  In_channel.with_open_bin src (fun ic ->
    List.iter (fun (name, s) ->
      let segment = ObjFile.make_id name in
      if name = "opaques" then
        let (t : Obj.t option array), _ = ObjFile.marshal_in_segment ih ~segment in
        ObjFile.marshal_out_segment oh ~segment (Array.make (Array.length t) None)
      else
        let oc, stop = ObjFile.marshal_out_binary oh ~segment in
        In_channel.seek ic s.ObjFile.pos;
        let data = really_input_string ic (Int64.to_int s.ObjFile.len) in
        Out_channel.output_string oc data;
        stop ()) segs);
  ObjFile.close_in ih;
  ObjFile.close_out oh

(* with zlib (camlzip): no file name and no time in the header, as gzip -n *)
let gzip ~level ~src ~dst =
  let oc = Gzip.open_out ~level dst in
  Fun.protect ~finally:(fun () -> Gzip.close_out oc) (fun () ->
    In_channel.with_open_bin src (fun ic ->
      let buf = Bytes.create 65536 in
      let rec loop () =
        let n = In_channel.input ic buf 0 65536 in
        if n > 0 then (Gzip.output oc buf 0 n; loop ()) in
      loop ()))

(* the installed packages of the opam switch at prefix, (name, version),
   from its switch-state (the "installed" list of "name.version"); none if
   prefix is not an opam switch *)
let installed_packages prefix =
  let f = Filename.concat prefix ".opam-switch/switch-state" in
  if not (Sys.file_exists f) then [] else
  let s = read_file f in
  match Str.search_forward (Str.regexp "^installed: *\\[") s 0 with
  | exception Not_found -> failwith (f ^ ": no installed packages")
  | i ->
      let stop = String.index_from s i ']' in
      let rec go i acc =
        match Str.search_forward (Str.regexp "\"\\([^\"]*\\)\"") s i with
        | j when j < stop ->
            let nv = Str.matched_group 1 s and next = Str.match_end () in
            (* package names have no dots *)
            let k = String.index nv '.' in
            go next ((String.sub nv 0 k, String.sub nv (k + 1) (String.length nv - k - 1)) :: acc)
        | _ | exception Not_found -> List.rev acc in
      go i []

(* the findlib packages declared by Declare ML Module "a" "b" ... in the .v
   file v *)
let ml_modules v =
  let s = read_file v and key = Str.regexp "Declare ML Module" in
  let str = Str.regexp "[ \t\r\n]*\"\\([^\"]*\\)\"" in
  let rec strings i acc =
    if Str.string_match str s i then strings (Str.match_end ()) (Str.matched_group 1 s :: acc)
    else i, acc in
  let rec go i acc =
    match Str.search_forward key s i with
    | j -> let i, acc = strings (Str.match_end ()) acc in go (max i (j + 1)) acc
    | exception Not_found -> acc in
  go 0 []

(* main *)

let () =
  let prefix = ref (Sys.getenv_opt "OPAM_SWITCH_PREFIX") in
  let dry_run = ref false and strict = ref false in
  let strip = ref false and compress = ref false and level = ref 9 in
  let out = ref None and coqlib = ref None in
  Arg.parse (Arg.align [
    "--prefix", Arg.String (fun s -> prefix := Some s),
      "PREFIX the prefix of the opam switch (default: $OPAM_SWITCH_PREFIX)";
    "--dry-run", Arg.Set dry_run, " only print the sizes";
    "--strict", Arg.Set strict, " fail if a file cannot be loaded with 31-bit integers";
    "--strip-opaques", Arg.Set strip, " strip the opaque proofs from the .vo files";
    "--compress", Arg.Set compress,
      " publish the .vo, .cma and .cmo files compressed with gzip (e.g. Foo.voz)";
    "--level", Arg.Set_int level, "N the gzip compression level (default: 9)";
    "--coqlib", Arg.String (fun s -> coqlib := Some s),
      "DIR Rocq's library (default: PREFIX/lib/coq)";
  ]) (fun s -> out := Some s) usage;
  let prefix = match !prefix with
    | Some p -> Unix.realpath p
    | None -> prerr_endline "no --prefix and no OPAM_SWITCH_PREFIX"; exit 2 in
  let out = match !out, !dry_run with
    | Some o, _ -> o
    | None, true -> Filename.get_temp_dir_name ()
    | None, false -> Arg.usage [] usage; exit 2 in
  let lib = Filename.concat prefix "lib" in
  let files = Hashtbl.create 2048 in (* relative path -> size *)
  let add path =
    let path = Unix.realpath path in
    if not (String.starts_with ~prefix:(prefix ^ "/") path) then begin
      Printf.eprintf "%s is not in %s\n" path prefix; exit 1 end;
    let rel = String.sub path (String.length prefix + 1) (String.length path - String.length prefix - 1) in
    Hashtbl.replace files rel (size path) in
  let add_tree d keep = List.iter add (walk d keep []) in

  (* findlib *)
  let findlib_conf = Filename.concat lib "findlib.conf" in
  if not (Sys.file_exists findlib_conf) then begin
    Printf.eprintf "%s: no findlib.conf, not the prefix of an opam switch\n" prefix; exit 1 end;
  Unix.putenv "OCAMLFIND_CONF" findlib_conf;
  Findlib.init ~config:findlib_conf ();
  add findlib_conf;
  if Sys.file_exists (findlib_conf ^ ".d") then add_tree (findlib_conf ^ ".d") (fun _ -> true);

  (* Rocq: its library, and the revision file; the paths are the ones of
     Rocq (Boot.Env) for this library. By default, the library is where
     rocq c of the prefix finds it when ROCQLIB is not set (from the
     prefix above its bin/) *)
  let coqlib = match !coqlib with
    | Some d -> d
    | None -> Filename.concat prefix Coq_config.coqlibsuffix in
  if not (Sys.file_exists (Filename.concat coqlib "theories/Init/Prelude.vo")) then begin
    Printf.eprintf "%s is not Rocq's library (no theories/Init/Prelude.vo): use --coqlib\n" coqlib;
    exit 1 end;
  let env = Boot.Env.init_with ~coqlib:(Some coqlib) in
  let path p = Boot.Path.to_string p in
  add_tree coqlib (fun n -> has_suffix n [".vo"; ".vos"]);
  (* Rocq's libraries, which every program loading plugins links: they are
     published, but never loaded *)
  let rocq_lib rel =
    let under d = String.starts_with ~prefix:(Unix.realpath (path d) ^ "/") (Filename.concat prefix rel) in
    under (Boot.Env.runtimelib env) && not (under (Boot.Env.plugins env)) in
  let rev = path (Boot.Env.revision env) in
  if Sys.file_exists rev then add rev;

  (* the plugins used by the libraries (Declare ML Module in their .v
     files), and the findlib packages they require: their META, and the
     bytecode in their directory. The packages linked in the programs are
     published too, but not read: the programs do not load them *)
  let plugins = List.concat_map ml_modules (walk coqlib (fun n -> has_suffix n [".v"]) [])
    |> List.sort_uniq compare in
  let plugins = List.filter (fun p ->
    match Fl_package_base.query p with
    | _ -> true
    | exception Fl_package_base.No_such_package _ ->
        Printf.eprintf "warning: no findlib package %s (Declare ML Module)\n" p; false) plugins in
  let closure = List.sort_uniq compare (plugins @ Fl_package_base.requires_deeply ~preds:[] plugins) in
  let dirs = List.map (fun p ->
    let meta = (Fl_package_base.query p).Fl_package_base.package_meta in
    if Sys.file_exists meta then add meta;
    Findlib.package_directory p) closure in
  List.iter (fun d ->
    Array.iter (fun n ->
      if has_suffix n [".cma"; ".cmo"] then add (Filename.concat d n)) (Sys.readdir d))
    (List.sort_uniq compare dirs);

  (* the programs *)
  List.iter (fun pkg ->
    let d = Filename.concat lib pkg in
    if Sys.file_exists d then add_tree d (fun n -> has_suffix n [".js"; ".wasm"]))
    [server_web_package; rocq_web_package];

  let rels = Hashtbl.fold (fun k _ acc -> k :: acc) files [] |> List.sort compare in

  (* prefetch: Init, the plugins it loads, the META files *)
  let init = Filename.concat (path (Boot.Env.corelib env)) "Init" in
  let rel_init =
    let r = Unix.realpath init in
    String.sub r (String.length prefix + 1) (String.length r - String.length prefix - 1) in
  let prefetch = List.filter (fun f ->
    String.starts_with ~prefix:(rel_init ^ "/") f || has_suffix f ["META"; "findlib.conf"]) rels in
  let prefetch = prefetch @ List.concat_map (fun v ->
    if not (Filename.check_suffix v ".v") then [] else
    List.concat_map (fun m ->
      let d = Findlib.package_directory m in
      List.filter (fun f -> Filename.dirname (Filename.concat prefix f) = d
                            && Filename.check_suffix f ".cma") rels)
      (ml_modules (Filename.concat init v))) (Array.to_list (Sys.readdir init)) in
  let prefetch = List.sort_uniq compare prefetch in

  (* the root in out, if it is one: its files (size, md5, compressed size),
     its 31-bit check, its compression level. Without md5 (versions 1 and
     2), all the files are written *)
  let old = Hashtbl.create 2048 and old_unloadable = Hashtbl.create 16 in
  let old_manifest = Filename.concat out "manifest.json" in
  let old_level =
    match Yojson.Safe.from_file old_manifest with
    | `Assoc m ->
        (match List.assoc_opt "files" m with
         | Some (`Assoc fs) -> List.iter (fun (rel, e) ->
             Hashtbl.replace old rel (match e with
               | `List [`Int n; `String h] -> Some (n, h, None)
               | `List [`Int n; `String h; `Int z] -> Some (n, h, Some z)
               | _ -> None)) fs
         | _ -> ());
        (match List.assoc_opt "unloadable" m with
         | Some (`Assoc l) ->
             List.iter (function rel, `String r -> Hashtbl.replace old_unloadable rel r | _ -> ()) l
         | _ -> ());
        (match List.assoc_opt "gzip" m with Some (`Int l) -> Some l | _ -> None)
    | _ -> None
    | exception (Sys_error _ | Yojson.Json_error _) -> None in

  (* write the files: strip, check, compress; unless the root has them *)
  let tmp = Filename.temp_file "make-web-root" ".vo" in
  let compressed = ref [] and unloadable = ref [] and out_size = ref 0 in
  let md5 = Hashtbl.create 2048 and written = ref 0 in
  List.iter (fun rel ->
    let src = Filename.concat prefix rel in
    let src =
      if !strip && Filename.check_suffix rel ".vo" then (strip_opaques ~src ~dst:tmp; tmp)
      else src in
    let n = size src and h = Digest.to_hex (Digest.file src) in
    Hashtbl.replace files rel n;
    Hashtbl.replace md5 rel h;
    let gz = !compress && has_suffix rel [".vo"; ".cma"; ".cmo"] in
    let dst = Filename.concat out rel in
    let pub = if gz then dst ^ "z" else dst in
    (* the published file is the one of the root, which is still there *)
    let up_to_date =
      match Hashtbl.find_opt old rel with
      | Some (Some (_, h', None)) -> h = h' && not gz && size_opt pub = Some n
      | Some (Some (_, h', Some z)) ->
          h = h' && gz && old_level = Some !level && size_opt pub = Some z
      | _ -> false in
    if has_suffix rel [".vo"; ".cma"] && not (rocq_lib rel) then
      Option.iter (fun r -> unloadable := (rel, r) :: !unloadable)
        (if up_to_date then Hashtbl.find_opt old_unloadable rel else check_int31 src);
    if up_to_date then begin
      if gz then compressed := (rel, size pub) :: !compressed;
      out_size := !out_size + size pub
    end else begin
      incr written;
      if not !dry_run then begin
        mkdir_p (Filename.dirname dst);
        (* the other form, published by an earlier run *)
        remove_if_exists (if gz then dst else dst ^ "z")
      end;
      if gz then begin
        let pub = if !dry_run then tmp ^ "z" else pub in
        gzip ~level:!level ~src ~dst:pub;
        compressed := (rel, size pub) :: !compressed;
        out_size := !out_size + size pub
      end else begin
        out_size := !out_size + n;
        if not !dry_run then copy_file src dst
      end
    end) rels;
  List.iter Sys.remove (List.filter Sys.file_exists [tmp; tmp ^ "z"]);
  (* the files of the root which are no longer in it *)
  let removed = Hashtbl.fold (fun rel _ acc ->
    if Hashtbl.mem files rel then acc else rel :: acc) old [] |> List.sort compare in
  if not !dry_run then
    List.iter (fun rel ->
      let dst = Filename.concat out rel in
      remove_if_exists dst; remove_if_exists (dst ^ "z");
      prune (Filename.dirname dst) out) removed;
  let unloadable = List.rev !unloadable and compressed = List.rev !compressed in
  List.iter (fun (rel, r) ->
    Printf.eprintf "warning: %s cannot be loaded with 31-bit integers: %s\n" rel r) unloadable;

  let srv = "lib/" ^ server_web_package and rocq_web = "lib/" ^ rocq_web_package in
  (* the versions of all the packages of the switch *)
  let packages = List.map (fun (n, v) -> n, `String v) (installed_packages prefix) in
  let str s = `String s and assoc l f = `Assoc (List.map (fun (k, v) -> k, f v) l) in
  let manifest = `Assoc ([
    "version", `Int 3;
    "prefix", str prefix;
    "server", str (srv ^ "/vsrocq_web.bc.wasm.js");
    "worker", str (srv ^ "/worker.js");
    "lazyfs", str (srv ^ "/lazyfs.js");
    "runner", str (srv ^ "/runner.js");
    "rocq", `Assoc ["c", str (rocq_web ^ "/rocq_c.bc.wasm.js");
                    "dep", str (rocq_web ^ "/rocq_dep.bc.wasm.js")];
    "args", `List (List.map str ["-coqlib"; coqlib; "-bytecode-compiler"; "no"]);
    "prefetch", `List (List.map str prefetch);
    "packages", `Assoc packages;
    "files", `Assoc (List.map (fun r ->
      let n = Hashtbl.find files r and h = Hashtbl.find md5 r in
      r, match List.assoc_opt r compressed with
         | Some z -> `List [`Int n; `String h; `Int z]
         | None -> `List [`Int n; `String h]) rels);
    "unloadable", assoc unloadable str;
    "opaque_proofs_available", `Bool (not !strip);
  ]
    @ (if !compress then ["gzip", `Int !level] else [])) in

  let total = List.fold_left (fun a r -> a + Hashtbl.find files r) 0 rels in
  let pre = List.fold_left (fun a r -> a + Hashtbl.find files r) 0 prefetch in
  let mb n = float_of_int n /. 1e6 in
  Printf.printf "%d files, %.1f MB; prefetch %d files, %.1f MB; published %.1f MB\n"
    (List.length rels) (mb total) (List.length prefetch) (mb pre) (mb !out_size);
  Printf.printf "%s %d files, removed %d\n" (if !dry_run then "would write" else "wrote")
    !written (List.length removed);
  if unloadable <> [] then begin
    Printf.eprintf "%d files cannot be loaded with 31-bit integers\n" (List.length unloadable);
    if !strict then exit 1
  end;
  if not !dry_run then begin
    Out_channel.with_open_text (Filename.concat out "manifest.json") (fun oc ->
      Yojson.Safe.pretty_to_channel oc manifest);
    (* GitHub Pages: do not process the files with Jekyll *)
    write_file (Filename.concat out ".nojekyll") ""
  end
