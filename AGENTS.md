# AGENTS.md — Catala Repository Guidelines

Read `CONTRIBUTING.md` first for general contribution policy (formatting,
comment style, AI-assisted contributions, pull request history/rebase rules,
language internationalization, and backend plugins) and
`.github/pull_request_template.md` for the PR checklist (`CHANGELOG.md` and
cross-repository updates for `catala-book`, `catala-examples`,
`catala-language-server`, `tree-sitter-catala`, `catala-format`,
`doc/syntax/`, and `syntax_highlighting/`).

This file documents additional codebase-specific conventions for working on
`catala`.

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
and `.woodpecker/main.yaml` in sync, do not add parallel CI pipelines alongside
Woodpecker, never run `opam update` inside CI jobs (update the CI images under
`gitlab.inria.fr/catala` instead), and note that compiler CI also builds
`catala-language-server` (breaking compiler library API changes require a
matching `catala-language-server` branch/PR).

```bash
# Build compiler, clerk, and plugins (make build also runs parser-messages + format)
dune build @all
dune build build_system/clerk.exe compiler/catala.exe

# Check formatting and promoted parser messages (required by CI `promoted` step)
dune build @fmt
make check-promoted   # runs `dune build @update-parser-messages @fmt`

# Auto-format OCaml files (uses .ocamlformat)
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

# Run local dev clerk + catala against another repo (e.g. catala-examples)
<catala>/_build/default/build_system/clerk.exe run \
  --exe=<catala>/_build/default/compiler/catala.exe <file.catala_fr> -s <Scope>

# Proof plugin build & Z3 tests (requires z3 / catala-proof deps)
dune build catala-proof.install
_build/default/build_system/clerk.exe test tests-extra/proof/
```

## 3. OCaml, `Format` & `Catala_utils` Idioms

- **Formatting.** Never mix unrelated reformatting into functional diffs, and
  do not change global `.ocamlformat` settings just to avoid wrapping a single
  comment.
- **Naming conventions.**
  - Printers taking `Format.formatter -> ... -> unit` are named `format` (or
    `format_*`), not `pp_*`; reserve `*_to_string` for functions returning
    `string`.
  - Avoid redundant module-name prefixes (`Path.to_list`, not
    `Path.path_to_list`).
- **`Format` & terminal width.**
  - Use `Format` boxes (`@[<v>`, `@[<hov 2>`, `@,`) rather than raw `"@\n"`
    newlines.
  - Use `Catala_utils.String.width` (not `String.length`) for UTF-8 terminal
    column widths; note `Print.punctuation` assumes 1-width tokens.
- **Use `Catala_utils` primitives consistently.**
  - Use `Catala_utils.File` (`File.(dir / f)`, `File.is_dir`,
    `File.with_out_channel`, `File.check_file`, `File.t` rather than internal
    `Global.file`) and call `Catala_utils.Path` directly (rather than legacy
    wrappers in `File`) instead of ad-hoc `Sys`/`Filename` calls.
  - Use `Mark.get` / `Mark.remove` on `Mark.ed` values instead of `fst`/`snd`.
  - Remember `Catala_utils.Map` defines a fresh `Not_found` per functor
    instance — catching `Stdlib.Not_found` will miss it.
  - Reuse `Expr.compare`, `Expr.Set.t`, `Print.UserFacing.*`,
    `Runtime.Value.equal`, and `Expr.embed_value` instead of re-implementing
    structural walks or string-based value comparisons.
  - Prefer compiled `Re` regexps over repeated string slicing/reallocation in
    hot scanning code, without redundant `Re.seq [x]` wrappers.
- **No new global mutable `ref`s.**
  - Global CLI options belong in `Catala_utils.Global.options`; scoped state
    (e.g. Ninja variables or pass state) must be passed explicitly rather than
    stored in module-level `ref`s (see `compiler/catala_utils/catala_utils.mld`).
- **Comments, `.mli`s & headers.**
  - Put accurate contributor name(s) and year in new `.ml`/`.mli` headers —
    never copy-paste unrelated author names.
  - Keep `.mli` docstrings concise (API contract only; implementation details
    stay in `.ml`). Avoid duplicating type definitions when a type alias
    suffices.
  - Do not write diff-contextual comments ("removed X because Y" belongs in the
    commit message), and delete stale comments when modifying code.
  - Document non-obvious invariants, `option` fields with narrow semantics, and
    public functions whose name alone is ambiguous.
- **Dependencies.**
  - Be conservative with new runtime/compiler dependencies. Prefer reusing
    `json-data-encoding` for structured JSON schemas rather than adding ad-hoc
    `yojson` serialization, and keep runtimes library-only without embedded
    parsers.
  - Mark dev-only opam dependencies with `with-dev-setup`.

## 4. Diagnostics, Errors & Exception Discipline

- **Pedagogical, actionable user errors.** Catala's primary users include
  lawyers and policy engineers, not compiler experts.
  - Explain *what* went wrong and *how to fix it* (concrete suggestions,
    available scope/identifier lists, or links to `catala-book` when deeper
    explanation helps).
  - Preserve helpful wording during error refactors; use `Print.typ` (not
    `Print.typ_debug`) for user-facing type errors unless debug info is
    specifically needed.
- **Unified reporting via `Catala_utils.Message`.**
  - Route all errors and warnings through `Message.error` / `Message.warning`
    so the LSP's message hook captures them uniformly. Never use
    `Printf.eprintf` or rogue `failwith` for user errors.
  - Use `Message.error ~internal:true` for compiler bugs / impossible states
    rather than `Failure`.
- **Exception handling.**
  - Match specific expected exceptions instead of catch-all `with _ ->`.
  - Preserve exception backtraces: do not run allocating helpers like
    `Format.asprintf` between catching and re-raising an exception.

## 5. Parser, Lexer, AST & Compiler Passes

- **Language & syntax restraint.**
  - Prefer a small number of orthogonal, general-purpose constructs over
    redundant syntactic sugar or ad-hoc keywords.
  - Preserve the parser invariant that two user identifiers never directly
    follow each other; reuse existing syntax (e.g. record syntax) where
    appropriate.
  - Keep all supported human-language lexers/printers (English, French, Polish)
    in sync, and keep localized `stdlib/` modules as separate readable per-language
    `.catala_*` files wrapping shared implementations.
  - Assume and mandate UTF-8 everywhere for Catala source files and I/O (note
    that `compiler/surface/lexer_xx.cppo.ml` itself stays Latin-1 as documented
    in `CONTRIBUTING.md`).
  - Beware Sedlex edge cases: handle CRLF (`Compl "\r\n"`) and avoid raw
    non-ASCII literals in Sedlex regexps that break older Sedlex versions.
- **Attributes.**
  - Declare attributes through `Shared_ast.Definitions` (`Pos.attr += ...` /
    `Plugin.register_attribute`), not ad-hoc lexer hacks; attribute payloads can
    be parsed as Surface AST rather than raw strings.
- **IR boundaries, performance & Bindlib.**
  - Bindlib variables live on `naked_gexpr` rather than `gexpr`: marks attach
    to enclosing expressions, so substitution retains the mark at the variable
    occurrence site rather than the substituted argument's mark.
  - Avoid unnecessary `Expr.rebox` calls; keep unboxed terms when a downstream
    pass already reboxes.
  - Avoid exponential expression duplication during desugaring (e.g. lift shared
    `or`-pattern branches into `let-in` bindings rather than duplicating them).
  - Reuse computed pass analyses (such as scope dependency graphs) across
    lints/checks rather than recomputing them.
  - Preserve qualified-identifier source positions cleanly for the LSP without
    breaking resolution of already-resolved identifiers.
- **CLI & Cmdliner hygiene.**
  - Use `Cmdliner.Arg.enum` backed by OCaml sum types for discrete CLI choices
    (provides `--help` documentation and shell completion automatically).
  - Avoid redundant or semantically ambiguous boolean CLI flags.
  - Do not silently drop user-explicit flags (e.g. `-O` when `--trace` is also
    explicitly passed).
  - Never drop generated/tracked manpage rules or `manpages.sexp` / `dune`
    stanzas.

## 6. Backends & Runtimes (OCaml, C, Python, Java)

- **Cross-backend parity & determinism.**
  - Check all target backends (`lcalc/to_ocaml.ml`, `scalc/to_c.ml`,
    `scalc/to_python.ml`, `scalc/to_java.ml`) when changing AST semantics or
    runtime behavior.
  - Keep generated imports/includes deterministically ordered (e.g.
    alphabetical) so unrelated dependency refactors do not churn generated code.
  - Normalize runtime error enums and error messages across backends.
  - Reserve target-language and runtime keywords in backend identifier
    avoidance.
  - Give generated intermediate variables descriptive names rather than opaque
    numeric suffixes.
- **Target-specific pitfalls.**
  - **C:** Never use OCaml's `%S` format specifier to emit C string literals;
    use `Catala_utils.String.quote`.
  - **Java:** Never emit `assert false` for unreachable/exhaustive-match
    fallbacks (throws `AssertionError` only when `-ea` is set; throw a proper
    runtime exception instead). Runtime value types implement `equalsTo` rather
    than overriding `Object.equals`.
  - **Python:** Runtime `Value` subclasses are immutable and override
    `__new__` rather than mutating attributes in `__init__`.

## 7. `clerk` Build System & Windows Support

- **Cross-platform paths & Ninja quoting (Linux, macOS, Windows).**
  - Represent Ninja expressions with `Ninja_utils.Expr` (`Word`, `Splice`,
    `Raw`) and `Clerk_utils.Var` (`Scalar` vs `Vector`). Store variable values
    verbatim with no embedded quotes, keep each shell argument as its own
    `Word`, and let emission apply context-appropriate quoting (Ninja paths vs
    shell command words) so paths with spaces (e.g. `C:\Program Files\...`)
    work cleanly.
  - On Windows, never rely on `\` escaping immediately before a closing `"` in
    command-line strings (`C:\path\"` breaks cmdline parsing).
  - Keep CLI-visible paths in `clerk` relative where possible, and pass
    `--directory` rather than changing CWD into `_build`.
  - When extending default Ninja variables via `--vars` / `clerk.toml`, preserve
    the base default (`~default:[s]`) instead of dropping it.
  - Prefer `clerk` subcommands or portable `Catala_utils.File` helpers over
    Unix-only shell one-liners in Ninja rules.
- **Separation of responsibilities.**
  - Keep compiler/language semantics (e.g. parsing and checking attributes) in
    `catala` and build/test orchestration in `clerk` — avoid ad-hoc
    intermediate serialization between them.
  - Put backend-specific build/install logic in `Clerk_backend` implementations
    rather than `clerk_driver.ml`, and reuse the module graph already computed
    in `Clerk_rules` instead of recomputing it.
  - Name Ninja rules after what they produce (`ocaml-cmxs`, `ocaml-object`),
    not misleading verbs.
  - Preserve `stdout` vs `stderr` separation on TTYs in `clerk_rules.ml` /
    `clerk_report.ml` so the live status bar is not corrupted.
- **Incremental builds & `restat` discipline.**
  - Any Ninja rule that may leave its output unchanged on a no-op must declare
    `restat = 1` (via `Ninja_utils.Binding.make`) and must avoid touching the
    output mtime when contents are byte-identical.
  - Whenever modifying staging or dependency edges in `clerk_rules.ml`, verify
    error-message source snippets, `catala html`/`latex` literate output, and
    `clerk test` / `clerk runtest` behavior.

## 8. Testing Expectations

- **Keep tests minimal and focused:** Append a case to an existing test file
  when it fits rather than creating a redundant single-case file or an overly
  elaborate multi-layer harness.
- **Where to add tests:**
  - OCaml unit tests (path handling, Ninja rules/escaping, Windows simulation
    via `with_os`): `compiler/tests.ml` (Alcotest, run via `dune runtest`).
  - Language / compiler / backend tests: inline ` ```catala-test-cli ` blocks
    in `tests/<topic>/{good,bad}/`.
  - Literate & Z3 proof tests: `tests-extra/literate/` and
    `tests-extra/proof/`.
- **Review `--reset` diffs carefully:** Always inspect `git diff` after running
  `clerk test --reset` and never commit stray rebase artifacts or unintended
  output changes.
