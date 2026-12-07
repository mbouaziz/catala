# AGENTS.md — Catala Repository Guidelines

Working guidelines for contributing to `catala`, derived from `CONTRIBUTING.md`,
`Makefile`, `.woodpecker/main.yaml`, `compiler/index.mld`, and maintainer code
reviews (`@AltGr`, `@denismerigoux`, `@vincent-botbol`, `@rprimet`).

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
```

## 2. Build, Format & Test Commands

The CI pipeline is defined in `.woodpecker/main.yaml` (using `DUNE_PROFILE=check`).
Before opening or updating a PR, verify locally:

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

## 3. OCaml & Compiler Coding Guidelines

Patterns consistently enforced in maintainer reviews:

- **Formatting (`ocamlformat 0.29.0`).** Every commit must satisfy
  `dune build @fmt` (80-column margin, `.ocamlformat` at repo root). Do not
  mix unrelated reformatting into functional diffs.
- **Comments: concise and durable.**
  - Never write tautological comments that restate the code (`CONTRIBUTING.md`,
    PR #1073).
  - Never write diff-contextual comments ("removed X because Y") — put
    rationale in the commit message or PR description instead (PR #1123).
  - *Do* document non-obvious AST invariants, `option` fields with narrow
    semantics, and public `.mli` functions whose name alone is ambiguous
    (PR #1069, #1073, #1075, #1145).
  - Keep `.mli` files clean: avoid repeating identical type definitions when a
    type alias suffices (PR #1101), and put accurate author attribution on new
    files rather than copy-pasting unrelated names (PR #1073).
- **Use `Catala_utils` primitives consistently.**
  - Report all user-facing errors and warnings via `Catala_utils.Message` —
    never raw `failwith` or `Printf.eprintf` for user errors.
  - Use `Catala_utils.File` (e.g. `File.(d / f)`, `File.is_dir`,
    `File.with_out_channel`, `File.check_file`) and `Catala_utils.Path` instead
    of ad-hoc `Sys`/`Filename` manipulation (PR #1073, #1140).
  - Do not introduce new global mutable `ref`s in compiler/clerk modules:
    global flags belong in `Catala_utils.Global.options`, and scoped data
    should be passed explicitly (PR #1073, `catala_utils.mld`).
  - Remember `Catala_utils.Map` specializes `Not_found` per functor instance —
    catching `Stdlib.Not_found` will miss it.
  - Do not use OCaml's `%S` escaping for C, JSON, or shell strings; use
    `Catala_utils.String.quote` or the backend's dedicated escaper (PR #1073).
  - Prefer `Re` compiled regexps over repeated string slicing/reallocation in
    hot lexing/scanning code (PR #1166), and avoid redundant `Re.seq [x]`
    wrappers (PR #1070).
- **Respect IR boundaries & Bindlib cost.**
  - Avoid unnecessary `Expr.rebox` calls; keep unboxed expressions when a
    subsequent traversal already reboxes (PR #1185).
  - Reuse existing generic traversals (`Expr.map`, `Runtime.Value.equal`,
    `Expr.embed_value`) instead of duplicating structural walks or string-based
    value comparisons (PR #1069, #1101).
  - Place new language features at the right IR level rather than creating
    exponential desugaring blowups (PR #1167).
- **CLI & Cmdliner hygiene.**
  - Use `Cmdliner.Arg.enum` with OCaml sum types for discrete CLI choices so
    `--help` and shell completion work automatically (PR #1175).
  - Avoid redundant or semantically ambiguous boolean CLI flags (PR #1101).
  - Never accidentally delete generated/tracked manpage rules or
    `manpages.sexp` / `dune` stanzas (PR #1129).
  - Mark dev-only opam dependencies with `with-dev-setup` (PR #1168).

## 4. `clerk` Build-System Guidelines

- **Cross-platform paths & Ninja quoting (Linux, macOS, Windows).**
  - Always represent Ninja values with `Ninja_utils.Expr` (`Word`, `Splice`,
    `Raw`) and `Clerk_utils.Var` (`Scalar` vs `Vector`). Keep each shell
    argument as its own `Word` so paths containing spaces (e.g.
    `C:\Program Files\...`) are quoted cleanly at emission without manual
    backslash escaping (PR #1073, #1118).
  - Never rely on Unix-only shell features or unescaped backslashes in Ninja
    commands; prefer `clerk` subcommands or portable `Catala_utils.File`
    helpers over shell one-liners when writing cross-platform build actions.
- **Separation of responsibilities.**
  - Keep compiler/language semantics in `catala` and build/test orchestration in
    `clerk` — avoid serializing ad-hoc intermediate files between them when an
    in-process or existing compiler interface fits (PR #1101).
  - Put backend-specific build/install rules inside `Clerk_backend`
    implementations rather than duplicating logic in `clerk_driver.ml`, and
    reuse data already computed in `Clerk_rules` instead of recomputing the
    module graph (PR #1093).
  - Name Ninja rules clearly after what they produce (e.g. `ocaml-cmxs`,
    `ocaml-object`, not misleading verbs like "linking" for `.cmx -> .cmxs`,
    PR #1124).
  - Preserve `stdout` vs `stderr` handling on TTYs in `clerk_rules.ml` /
    `clerk_report.ml` so the live status line is not garbled (PR #1116).
- **Incremental & `restat` discipline.**
  - Any Ninja rule that conditionally leaves its output untouched on a no-op
    must declare `restat = 1` (via `Ninja_utils.Binding.make`) and must avoid
    touching the output mtime when contents are byte-identical.
  - Verify error-message source snippets, `catala html` / `catala latex`
    literate output, and `clerk test` / `clerk runtest` behavior whenever
    changing staging or dependency edges in `clerk_rules.ml`.

## 5. Testing Expectations

- **Write a pinning test first** that reproduces the bug or missing behavior
  before applying the fix, and verify it passes afterward.
- **Where to add tests:**
  - OCaml-level unit tests (path handling, Ninja expression/rule generation,
    escaping, Windows simulation via `with_os`): `compiler/tests.ml`
    (Alcotest, run by `dune runtest`).
  - Language / compiler / backend tests: inline ` ```catala-test-cli ` blocks
    in `tests/<topic>/{good,bad}/`. Append to an existing test file when it
    fits rather than creating redundant single-case files (PR #1170).
  - Literate & Z3 proof tests: `tests-extra/literate/` and
    `tests-extra/proof/`.
- **Always review `git diff` after `--reset`** on inline tests; never blindly
  promote unexpected changes.

## 6. Commit & Pull Request Hygiene

- **Linear, atomic history:** Rebase onto `master` (no merge commits in PR
  branches). Every commit should build cleanly (`CONTRIBUTING.md`).
- **Focused scope:** Keep changes strictly within the PR's stated goal — split
  orthogonal fixes or refactors into separate PRs (PR #1138, `CONTRIBUTING.md`).
- **PR descriptions & AI policy (`CONTRIBUTING.md`):** Contributors must
  understand every line they submit, author a clear PR description explaining
  motivation and verification, and keep changes tightly scoped.
- **Changelog & downstream repos:** Update `CHANGELOG.md` only for significant
  user-visible changes (PR #1072). Note any follow-up needed in
  `catala-book`, `catala-examples`, or `catala-language-server` when changing
  CLI flags, syntax, or public library APIs.
