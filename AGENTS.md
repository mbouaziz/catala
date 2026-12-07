# AGENTS.md — Catala Repository Guidelines

Working guidelines for contributing to `catala`.

**Sources:** `CONTRIBUTING.md`, `.github/pull_request_template.md`, `Makefile`,
`.woodpecker/main.yaml`, `compiler/index.mld`, and a full crawl of maintainer
code reviews on `CatalaLang/catala` (all 2,094 inline review comments across
PRs #70–#1185, 1,000 recent PR/issue comments, and 35 review summaries from
`@AltGr`, `@denismerigoux`, `@vincent-botbol`, `@rprimet`, `@adelaett`,
`@EmileRolley`, and `@rmonat`) plus 115 inline review comments on
`CatalaLang/catala-language-server`. (`zulip.catala-lang.org` requires
authentication and is not publicly crawlable.)

## 1. Repository & Architecture Map

The compiler follows a Nanopass pipeline orchestrated by `compiler/driver.ml`:

```text
compiler/
  catala_utils/   Shared utilities: Message, Pos, Mark, Uid, Map, File, Path, Cli, Global, Hash, String
  surface/        Sedlex lexers (en/fr/pl), Menhir parser, literate separation, interface loading
  desugared/      Name resolution, disambiguation, linting, exception-tree preparation
  scopelang/      Rule trees, intra-scope deps, overload resolution, subscope thunking, typechecking
  dcalc/          Default calculus (scopes -> functions, interpreter, invariant checks, autotest)
  lcalc/          Lambda calculus (default compilation, closure conversion, monomorphisation, split, OCaml)
  scalc/          Statement calculus (Python, C, Java backends)
  shared_ast/     Shared typed AST (Bindlib), operators, interpreter, encoding, trace handling
  literate/       HTML / LaTeX literate weaving
  verification/   Static verification condition generator and Z3 backend (package: catala-proof)
  plugins/        Dynamically-loaded backend plugins (Driver.Plugin.register)
build_system/     Clerk: Ninja-based build & test runner
  clerk_utils/    Scan, Poll, Module_graph, Var (typed Ninja scalars/vectors), Diff
  clerk_lib/      Clerk_cli, Clerk_config (clerk.toml parsing)
  clerk_backend/  Per-backend Ninja rules & flags (common, ocaml, c, python, java, flags, backend_paths)
  clerk_rules.ml  Module graph -> Ninja manifest generation
  clerk_driver.ml CLI entrypoints (`build`, `test`, `run`, `start`, ...)
  clerk_runtest.ml / clerk_report.ml  Inline `catala-test-cli` execution & reporting
runtimes/         Target runtimes (ocaml, c, python, java, jsoo)
stdlib/           Standard library `.catala_*` modules
tests/            Core inline `catala-test-cli` test suite (`<topic>/{good,bad}/`)
tests-extra/      Extra tests (literate HTML/LaTeX, `proof/` Z3 tests)
doc/syntax/       Syntax cheat sheets (`syntax_*.catala_*`, `catala_*.typ`)
syntax_highlighting/  Editor grammar plugins
```

## 2. Build, Format & Test Commands

CI runs via `.woodpecker/main.yaml` (with `DUNE_PROFILE=check`). Keep `Makefile`
and `.woodpecker/main.yaml` in sync; do not add parallel CI pipelines alongside
Woodpecker (PR #1173), and keep CI images under `gitlab.inria.fr/catala`
(PR #1117).

```bash
# Build compiler, clerk, and plugins (make build also runs parser-messages + format)
dune build @all
dune build build_system/clerk.exe compiler/catala.exe

# Check formatting and promoted parser messages (required by CI `promoted` step)
dune build @fmt
make check-promoted   # runs `dune build @update-parser-messages @fmt`

# Auto-format OCaml files (uses .ocamlformat, pinned to ocamlformat 0.29.0)
dune build @fmt --auto-promote

# Unit tests (Alcotest in compiler/tests.ml)
dune build @for-tests @runtest   # or `make unit-tests`

# Inline Catala test suite
_build/default/build_system/clerk.exe test tests/
_build/default/build_system/clerk.exe test tests-extra/ doc/
_build/default/build_system/clerk.exe test tests/ --test-flags=-O
_build/default/build_system/clerk.exe test tests/ --test-flags=--whole-program

# Run a single test file (stdout, no diff) or update expected output
_build/default/build_system/clerk.exe runtest tests/<path>.catala_en
_build/default/build_system/clerk.exe test tests/<path>.catala_en --reset

# Proof plugin build & Z3 tests (requires z3 / catala-proof deps)
dune build catala-proof.install
_build/default/build_system/clerk.exe test tests-extra/proof/
```

## 3. OCaml, `Format` & `Catala_utils` Idioms

- **Formatting (`ocamlformat 0.29.0`).** Every commit must pass `dune build @fmt`
  (80-column margin). Never mix unrelated reformatting into functional diffs, and
  do not change global `.ocamlformat` settings just to avoid wrapping a single
  comment (PR #1021).
- **Naming conventions.**
  - Printers taking `Format.formatter -> ... -> unit` are named `format` (or
    `format_*`), not `pp_*`; reserve `*_to_string` for functions returning
    `string` (PR #636, #955).
  - Avoid redundant module-name prefixes (`Path.to_list`, not
    `Path.path_to_list`, PR #1073).
- **`Format` & terminal width.**
  - Use `Format` boxes (`@[<v>`, `@[<hov 2>`, `@,`) rather than raw `"@\n"`
    newlines (PR #955).
  - Use `Catala_utils.String.width` (not `String.length`) for UTF-8 terminal
    column widths (PR #984); note `Print.punctuation` assumes 1-width tokens
    (PR #1075).
- **Use `Catala_utils` primitives consistently.**
  - Use `Catala_utils.File` (`File.(dir / f)`, `File.is_dir`,
    `File.with_out_channel`, `File.check_file`, `File.t` rather than internal
    `Global.file`) and `Catala_utils.Path` instead of ad-hoc `Sys`/`Filename`
    calls (PR #819, #955, #1073, #1140).
  - Use `Mark.get` / `Mark.remove` on `Mark.ed` values instead of `fst`/`snd`
    (PR #659).
  - Remember `Catala_utils.Map` defines a fresh `Not_found` per functor
    instance — catching `Stdlib.Not_found` will miss it.
  - Reuse `Expr.compare`, `Expr.Set.t`, `Print.UserFacing.*`,
    `Runtime.Value.equal`, and `Expr.embed_value` instead of re-implementing
    structural walks or string-based value comparisons (PR #615, #984, #1069,
    #1101).
  - Prefer compiled `Re` regexps over repeated string slicing/reallocation in
    hot scanning code (PR #1166), without redundant `Re.seq [x]` wrappers
    (PR #1070).
- **No new global mutable `ref`s.**
  - Global CLI options belong in `Catala_utils.Global.options`; scoped state
    (e.g. Ninja variables or pass state) must be passed explicitly rather than
    stored in module-level `ref`s (PR #1073, `catala_utils.mld`).
- **Comments, `.mli`s & headers.**
  - Add the Apache-2.0 header with accurate contributor name(s) and year to
    every new `.ml`/`.mli` — never copy-paste unrelated author names (PR #610,
    #848, #1024, #1073).
  - Keep `.mli` docstrings concise (API contract only; implementation details
    stay in `.ml`, PR #610). Avoid duplicating type definitions when a type
    alias suffices (PR #1101).
  - Never write tautological comments or diff-contextual comments ("removed X
    because Y" belongs in the commit message, PR #1073, #1123), and delete
    stale comments when modifying code (PR #1016).
  - *Do* document non-obvious invariants, `option` fields with narrow semantics,
    and public functions whose name alone is ambiguous (PR #1069, #1073, #1075,
    #1145).
- **Dependencies.**
  - Be conservative with new runtime/compiler dependencies (PR #934, #1092).
    Prefer reusing `json-data-encoding` for structured JSON schemas rather than
    adding ad-hoc `yojson` serialization (PR #1088, #1092), and keep runtimes
    library-only without embedded parsers (PR #579).
  - Mark dev-only opam dependencies with `with-dev-setup` (PR #1168).

## 4. Diagnostics, Errors & Exception Discipline

- **Pedagogical, actionable user errors.** Catala's primary users include
  lawyers and policy engineers, not compiler experts (PR #611, #877, #1022,
  #1099).
  - Explain *what* went wrong and *how to fix it* (concrete suggestions,
    available scope/identifier lists, or links to `catala-book` when deeper
    explanation helps, PR #877, #928, #1022, #1099).
  - Never regress helpful wording during error refactors (PR #597, #611,
    #1013); use `Print.typ` (not `Print.typ_debug`) for user-facing type errors
    unless debug info is specifically needed (PR #631).
- **Unified reporting via `Catala_utils.Message`.**
  - Route all errors and warnings through `Message.error` / `Message.warning`
    so the LSP's message hook captures them uniformly (PR #743). Never use
    `Printf.eprintf` or rogue `failwith` for user errors.
  - Use `Message.error ~internal:true` for compiler bugs / impossible states
    rather than `Failure` (PR #630).
- **Exception handling.**
  - Match specific expected exceptions instead of catch-all `with _ ->`
    (PR #605).
  - Preserve exception backtraces: do not run allocating helpers like
    `Format.asprintf` between catching and re-raising an exception (PR #1069).

## 5. Parser, Lexer, AST & Compiler Passes

- **Language & syntax restraint.**
  - Prefer a small number of orthogonal, general-purpose constructs over
    redundant syntactic sugar or ad-hoc keywords (PR #903).
  - Preserve the parser invariant that two user identifiers never directly
    follow each other; reuse existing syntax (e.g. record syntax) where
    appropriate (PR #770, #1157, #1158).
  - Keep all supported human-language lexers/printers (English, French, Polish)
    in sync (PR #1013).
  - Beware Sedlex edge cases: handle CRLF (`Compl "\r\n"`) and avoid raw
    non-ASCII literals in Sedlex regexps that break older Sedlex versions
    (PR #770, #855).
- **Attributes.**
  - Declare attributes through `Shared_ast.Definitions` (`Pos.attr += ...` /
    `Plugin.register_attribute`), not ad-hoc lexer hacks; remember attribute
    payloads can be parsed as Surface AST rather than raw strings (PR #1101).
- **IR boundaries, performance & Bindlib.**
  - Avoid unnecessary `Expr.rebox` calls; keep unboxed terms when a downstream
    pass already reboxes (PR #1185).
  - Avoid exponential expression duplication during desugaring (e.g. lift shared
    `or`-pattern branches into `let-in` bindings rather than duplicating them,
    PR #1167, #1176).
  - Reuse computed pass analyses (such as scope dependency graphs) across
    lints/checks rather than recomputing them (PR #1171).
  - Preserve qualified-identifier source positions cleanly for the LSP without
    breaking resolution of already-resolved identifiers (PR #1014).
- **CLI & Cmdliner hygiene.**
  - Use `Cmdliner.Arg.enum` backed by OCaml sum types for discrete CLI choices
    (gives `--help` documentation and shell completion for free, PR #1175).
  - Avoid redundant or semantically ambiguous boolean CLI flags (PR #1101).
  - Do not silently drop user-explicit flags (e.g. `-O` when `--trace` is also
    explicitly passed, PR #1138).
  - Never drop generated/tracked manpage rules or `manpages.sexp` / `dune`
    stanzas (PR #1129).

## 6. Backends & Runtimes (OCaml, C, Python, Java)

- **Cross-backend parity & determinism.**
  - Check all target backends (`lcalc/to_ocaml.ml`, `scalc/to_c.ml`,
    `scalc/to_python.ml`, `scalc/to_java.ml`) when changing AST semantics or
    runtime behavior.
  - Keep generated imports/includes deterministically ordered (e.g.
    alphabetical) so unrelated dependency refactors do not churn generated code
    (PR #948).
  - Normalize runtime error enums and error messages across backends (PR #809).
  - Reserve target-language and runtime keywords in backend identifier
    avoidance (PR #1194).
  - Give generated intermediate variables descriptive names rather than opaque
    numeric suffixes (PR #671).
- **Target-specific pitfalls.**
  - **C:** Never use OCaml's `%S` format specifier to emit C string literals;
    use `Catala_utils.String.quote` (PR #1073).
  - **Java:** Never emit `assert false` for unreachable/exhaustive-match
    fallbacks (throws `AssertionError` only when `-ea` is set; throw a proper
    runtime exception instead, PR #835).
  - **Python:** Runtime `Value` subclasses are immutable and override
    `__new__` rather than mutating attributes in `__init__` (PR #974).

## 7. `clerk` Build System, Windows & CI

- **Cross-platform paths & Ninja quoting (Linux, macOS, Windows).**
  - Represent Ninja expressions with `Ninja_utils.Expr` (`Word`, `Splice`,
    `Raw`) and `Clerk_utils.Var` (`Scalar` vs `Vector`). Keep each shell
    argument as its own `Word` so paths containing spaces (e.g.
    `C:\Program Files\...`) are quoted cleanly at emission (PR #1073, #1118).
  - On Windows, never rely on `\` escaping immediately before a closing `"` in
    command-line strings (`C:\path\"` breaks cmdline parsing, PR #1118), and do
    not pass raw OS paths to `Uri.parse` (LSP PR #265).
  - Keep CLI-visible paths in `clerk` relative where possible (PR #693), and
    pass `--directory` rather than changing CWD into `_build` (PR #757).
  - When extending default Ninja variables via `--vars` / `clerk.toml`, preserve
    the base default (`~default:[s]`) instead of dropping it (PR #1118).
  - Prefer `clerk` subcommands or portable `Catala_utils.File` helpers over
    Unix-only shell one-liners in Ninja rules.
- **Separation of responsibilities.**
  - Keep compiler/language semantics (e.g. parsing and checking attributes) in
    `catala` and build/test orchestration in `clerk` — avoid ad-hoc
    intermediate serialization between them (PR #1101).
  - Put backend-specific build/install logic in `Clerk_backend` implementations
    rather than `clerk_driver.ml`, and reuse the module graph already computed
    in `Clerk_rules` instead of recomputing it (PR #1093).
  - Name Ninja rules after what they produce (`ocaml-cmxs`, `ocaml-object`),
    not misleading verbs (PR #1124).
  - Preserve `stdout` vs `stderr` separation on TTYs in `clerk_rules.ml` /
    `clerk_report.ml` so the live status bar is not corrupted (PR #1116).
- **Incremental builds & `restat` discipline.**
  - Any Ninja rule that may leave its output unchanged on a no-op must declare
    `restat = 1` (via `Ninja_utils.Binding.make`) and must avoid touching the
    output mtime when contents are byte-identical.
  - Whenever modifying staging or dependency edges in `clerk_rules.ml`, verify
    error-message source snippets, `catala html`/`latex` literate output, and
    `clerk test` / `clerk runtest` behavior.

## 8. Testing Expectations

- **Pinning test first:** Write a minimal test reproducing the bug or missing
  behavior before applying the fix, and confirm it passes afterward.
- **Keep tests minimal and focused.** Reviewers push back on overly elaborate
  multi-layer test harnesses or creating a new test file when appending a case
  to an existing test file suffices (PR #1170, #1176, #1183).
- **Where to add tests:**
  - OCaml unit tests (path handling, Ninja rules/escaping, Windows simulation
    via `with_os`): `compiler/tests.ml` (Alcotest, run via `dune runtest`).
  - Language / compiler / backend tests: inline ` ```catala-test-cli ` blocks
    in `tests/<topic>/{good,bad}/`.
  - Literate & Z3 proof tests: `tests-extra/literate/` and
    `tests-extra/proof/`.
- **Review `--reset` diffs carefully:** Always inspect `git diff` after running
  `clerk test --reset` and never commit stray rebase artifacts or unintended
  output changes (PR #843).

## 9. Commit, PR & Cross-Repo Hygiene

- **Linear, atomic history:** Rebase onto `master` (no merge commits). Every
  commit must build cleanly (`CONTRIBUTING.md`).
- **Focused scope:** Keep each PR strictly within one stated goal — split
  independent fixes or refactors into separate PRs (PR #1138, `CONTRIBUTING.md`).
- **PR quality (`CONTRIBUTING.md`, `.github/pull_request_template.md`):**
  Contributors must understand every line they propose and write a clear,
  human-authored PR description covering motivation and verification.
- **`CHANGELOG.md`:** Only add entries for significant user-visible changes —
  do not mirror routine git history (PR #1072, #1150).
- **Synchronized downstream repos** (per `.github/pull_request_template.md` and
  reviews PR #804, #835, #1129, #1166, #1195):
  - *User-facing features / CLI / breaking changes:* update `catala-book` (EN &
    FR), `catala-examples`, and `catala-language-server` as applicable.
  - *Syntax changes:* update `doc/syntax/syntax_*.catala_*`,
    `doc/syntax/catala_*.typ`, all grammars in `syntax_highlighting/`,
    `CatalaLang/tree-sitter-catala`, and `CatalaLang/catala-format`.
