(* This file is part of the Catala build system, a specification language for
   tax and social benefits computation rules. Copyright (C) 2020 Inria,
   contributors: Louis Gesbert <louis.gesbert@inria.fr>

   Licensed under the Apache License, Version 2.0 (the "License"); you may not
   use this file except in compliance with the License. You may obtain a copy of
   the License at

   http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS, WITHOUT
   WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the
   License for the specific language governing permissions and limitations under
   the License. *)

open Catala_utils
module L = Surface.Lexer_common

type item = {
  file_name : File.t;
  module_def : string Mark.pos option;
  is_stdlib : bool;
  extrnal : bool;
  used_modules : string Mark.pos list;
  included_files : File.t Mark.pos list;
  has_inline_tests : bool;
  has_scope_tests : int Lazy.t;
}

let libcatala = "libcatala"

let catala_suffix_regex =
  Re.(
    compile
      (seq [str ".catala_"; group (seq [alpha; alpha]); opt (str ".md"); eos]))

let test_command_args =
  let open Re in
  let re =
    compile
    @@ seq
         [
           bos;
           char '$';
           rep space;
           str "catala";
           rep space;
           group (rep1 notnl);
           char '\n';
         ]
  in
  fun str ->
    exec_opt re str |> Option.map (fun g -> String.trim (Re.Group.get g 1))

let get_lang file =
  Option.bind (Re.exec_opt catala_suffix_regex file)
  @@ fun g -> List.assoc_opt (Re.Group.get g 1) Catala_utils.Cli.languages

let rec has_test_scope ~lang file =
  (* Note: if efficiency becomes a problem, this could rely on a cached index of
     file items *)
  let lang = Option.value (get_lang file) ~default:lang in
  let rec scan lines =
    match Seq.uncons lines with
    | Some ((_, L.LINE_TEST_ATTRIBUTE, _), _) -> true
    | Some ((_, L.LINE_INCLUDE f, _), lines) ->
      let f = if Filename.is_relative f then File.(file /../ f) else f in
      scan lines || has_test_scope ~lang f
    | Some (_, lines) -> scan lines
    | None -> false
  in
  scan (Surface.Parser_driver.lines file lang)

let rec count_test_scopes ~lang file =
  (* Note: if efficiency becomes a problem, this could rely on a cached index of
     file items *)
  let lang = Option.value (get_lang file) ~default:lang in
  let rec scan lines =
    match Seq.uncons lines with
    | Some ((_, L.LINE_TEST_ATTRIBUTE, _), lines) -> 1 + scan lines
    | Some ((_, L.LINE_INCLUDE f, _), lines) ->
      let f = if Filename.is_relative f then File.(file /../ f) else f in
      scan lines + count_test_scopes ~lang f
    | Some (_, lines) -> scan lines
    | None -> 0
  in
  scan (Surface.Parser_driver.lines file lang)

let catala_file (file : File.t) (lang : Catala_utils.Global.backend_lang) : item
    =
  let rec parse
      (lines :
        (string * L.line_token * (Lexing.position * Lexing.position)) Seq.t)
      n
      acc =
    match Seq.uncons lines with
    | None -> acc
    | Some ((_, line, lpos), lines) -> (
      let pos = Pos.from_lpos lpos in
      parse lines (n + 1)
      @@
      match line with
      | L.LINE_INCLUDE f ->
        let f = if Filename.is_relative f then File.(file /../ f) else f in
        { acc with included_files = Mark.add pos f :: acc.included_files }
      | L.LINE_MODULE_DEF (m, extrnal) ->
        { acc with module_def = Some (Mark.add pos m); extrnal }
      | L.LINE_MODULE_USE m ->
        { acc with used_modules = Mark.add pos m :: acc.used_modules }
      | L.LINE_INLINE_TEST -> { acc with has_inline_tests = true }
      | L.LINE_TEST_ATTRIBUTE ->
        { acc with has_scope_tests = lazy (Lazy.force acc.has_scope_tests + 1) }
      | _ -> acc)
  in
  let item =
    parse
      (Surface.Parser_driver.lines file lang)
      1
      {
        file_name = file;
        module_def = None;
        is_stdlib = not (Filename.is_relative file);
        extrnal = false;
        used_modules = [];
        included_files = [];
        has_inline_tests = false;
        has_scope_tests = lazy 0;
      }
  in
  let has_scope_tests =
    lazy
      ((* If there are includes, they must be checked for test scopes as well *)
       List.fold_left
         (fun count l ->
           let included_file = Mark.remove l in
           if File.check_file included_file = None then
             Message.error ~kind:Parsing ~pos:(Mark.get l)
               "Included file '%s' is not a regular file or does not exist."
               included_file;
           count + count_test_scopes ~lang included_file)
         (Lazy.force item.has_scope_tests)
         item.included_files)
  in
  { item with has_scope_tests }

let dir d : item list =
  File.scan_dir d
  |> List.filter_map (fun f ->
      match get_lang f with
      | None -> None
      | Some lang -> Some (catala_file f lang))

let tree (root : File.t) ?(includes : File.Set.t option) :
    (File.t * File.t list * item list) Seq.t =
  let filter_dirs =
    match includes with
    | Some inc -> (
      fun d ->
        (* we need to keep scanning if any include direcory is below d *)
        match
          File.Set.find_first_opt
            File.(fun d1 -> compare (d1 / "") (d / "") >= 0)
            inc
        with
        | None -> false
        | Some d1 ->
          String.starts_with
            ~prefix:File.(String.lowercase_ascii d / "")
            File.(String.lowercase_ascii d1 / ""))
    | None -> File.not_hidden
  in
  File.scan_tree
    (fun f ->
      if
        not
          (match includes with
          | None -> true
          | Some inc -> File.(Set.mem (dirname f) inc))
      then None
      else
        match get_lang f with
        | None -> None
        | Some lang -> Some (catala_file f lang))
    ~filter_dirs root

let target_basename t =
  match t.module_def with
  | Some m -> String.to_id (Mark.remove m)
  | None -> String.to_id File.(remove_extension (basename t.file_name))

let target_file_name t =
  let open File in
  let dir = if t.is_stdlib then libcatala else File.dirname t.file_name in
  dir / target_basename t

let include_dirs ~config =
  let open File in
  let exclude_dirs =
    String.Set.of_list config.Clerk_cli.file.global.exclude_dirs
    |> String.Set.add config.Clerk_cli.file.global.build_dir
    |> String.Set.add config.Clerk_cli.file.global.target_dir
  in
  let rec incl (seen, acc) d =
    if String.Set.mem d seen then seen, acc
    else
      let entries = try Sys.readdir d with Sys_error _ -> [||] in
      let entries = Seq.filter not_hidden (Array.to_seq entries) in
      let subdirs, files =
        Seq.partition
          (fun f -> try Sys.is_directory (d / f) with Sys_error _ -> false)
          entries
      in
      let seen = String.Set.add d seen in
      let acc =
        if Seq.exists (fun f -> get_lang f <> None) files then
          String.Set.add d acc
        else acc
      in
      Seq.fold_left (fun acc2 f -> incl acc2 (d / f)) (seen, acc) subdirs
  in
  let _, inc =
    List.fold_left
      (fun acc2 d -> incl acc2 d)
      (exclude_dirs, String.Set.empty)
      config.file.global.include_dirs
  in
  String.Set.elements inc

let re_code_open =
  Re.(
    compile
    @@ whole_string
    @@ seq [rep blank; str "```catala"; opt (str "-metadata"); rep blank])

let re_fence_close =
  Re.(compile @@ whole_string @@ seq [rep blank; str "```"; rep blank])

let re_raw_open = Re.(compile @@ seq [bos; rep blank; str "```"])
let re_heading = Re.(compile @@ seq [bos; rep1 (char '#'); any])

let strip_prose (contents : string) : string =
  let len = String.length contents in
  let buf = Buffer.create len in
  let pending_blanks = ref 0 in
  let state = ref `Law in
  let keep raw_line =
    for _ = 1 to !pending_blanks do
      Buffer.add_char buf '\n'
    done;
    pending_blanks := 0;
    Buffer.add_string buf raw_line
  in
  let rec loop i =
    if i >= len then ()
    else
      let next_nl =
        match String.index_from_opt contents i '\n' with
        | Some j -> j + 1
        | None -> len
      in
      let raw_line = String.sub contents i (next_nl - i) in
      let body_end =
        let j =
          if next_nl > i && contents.[next_nl - 1] = '\n' then next_nl - 1
          else next_nl
        in
        if j > i && contents.[j - 1] = '\r' then j - 1 else j
      in
      let body = String.sub contents i (body_end - i) in
      (match !state with
      | `Law ->
        if Re.execp re_code_open body then (
          keep raw_line;
          state := `Code)
        else if Re.execp re_raw_open body then (
          incr pending_blanks;
          state := `Raw)
        else if (body <> "" && body.[0] = '>') || Re.execp re_heading body then
          keep raw_line
        else incr pending_blanks
      | `Code ->
        keep raw_line;
        if Re.execp re_fence_close body then state := `Law
      | `Raw ->
        incr pending_blanks;
        if Re.execp re_fence_close body then state := `Law);
      loop next_nl
  in
  loop 0;
  if !state = `Raw then contents else Buffer.contents buf

let stage_code_file ~src ~dst =
  let staged = strip_prose (File.contents src) in
  let unchanged = File.exists dst && String.equal (File.contents dst) staged in
  if not unchanged then (
    File.ensure_dir (File.dirname dst);
    File.with_out_channel ~bin:true dst (fun oc -> output_string oc staged))
