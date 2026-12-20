# Repository Guidelines

## Project Overview

`wt` is a single-crate, zero-dependency Rust CLI (edition 2021, macOS and Linux) that resolves, creates, switches, removes, and overlays git worktrees under `~/.worktrees/<path-key>/<branch>`. It replaces an earlier shell implementation and pairs with external shell wrappers (via `--cd-file`) so `cd` happens in the caller's shell.

## Architecture & Data Flow

`wt` has a binary target only (`src/main.rs`) with three internal modules (`repo`, `actions`, `overlay`), no `src/lib.rs`, and no third-party crates. It shells out synchronously to `git`, `just`, `fzf`, and `$WT_SHELL`.

```text
argv ─▶ main::parse_args() ─▶ Args ─▶ actions::dispatch(&args)
                                          │
          ┌───────────────────────────────┼───────────────────────────────┐
          ▼                               ▼                               ▼
     repo::home_real()           actions::cmd_<verb>()             overlay::apply()
     repo::repo_root()           git -C <root> worktree …          symlink farm from
     repo::find_registered()     write_cd_file() / exec()          main worktree
```

### Request Pipeline

1. **CLI parsing (`src/main.rs`)**: `parse_args` accepts flags in any position (`--allow-home`, `--force`, `--repo <path>`, `--cd-file <path>`, `-h`/`--help`, `-V`/`--version`). Positional arguments classify into: `[]` → hidden `picker` action; `[x]` where `x` is in `ACTIONS` (`path`, `resolve`, `switch`, `create`, `remove`, `list`, `verify`, `shell`, `overlay`) → that action; `[x]` otherwise → `switch <x>`; `[a, b]` with `a ∈ ACTIONS` → action `a` on branch `b`; anything else → exit 2. `verify` and `shell` implicitly set `allow_home = true`; `verify` rejects `--repo`.
2. **Repository discovery (`src/repo.rs`)**: `home_real()` canonicalizes `$HOME`. `repo_root()` returns `home_real` directly when `allow_home` is set (it checks that `$HOME` is a git repo via `git rev-parse --git-dir` and ignores `--repo`), otherwise runs `git rev-parse --path-format=absolute --git-common-dir` and strips `/.git` rather than using `--show-toplevel` (which points at a linked worktree when invoked inside one).
3. **Worktree resolution & mutation (`src/actions.rs`)**: Most verbs run `repo::worktree_prune(&repo_root)` (ignoring errors) before lookup. `find_registered()` parses `git worktree list --porcelain` into `WorktreeRecord { path, branch, detached }`. It returns the path of whichever registered worktree has the matching branch, with no check on where that path lives (arbitrary registered directories are accepted). `do_switch_or_create()` resolves branch creation in strict precedence: local `refs/heads/<b>` → remote `refs/remotes/origin/<b>` (`-b <b> --track origin/<b>`) → new branch from `HEAD` (`-b <b>`), after pruning, rejecting non-empty target dirs, and running `git fetch --prune origin` when `origin` exists.
4. **Overlay symlinks (`src/overlay.rs`)**: Invoked by `switch`, `create`, `overlay`, and `picker` (not `path`, `resolve`, `list`, `remove`, `verify`, or `shell`). Reads `${WT_OVERLAY_DIR:-$HOME/.config/wt/overlay}/<path-key>` (falling back to `default`), symlinks listed relative paths from the main worktree into the target worktree, skips missing sources and existing symlinks, is a no-op (`wt: overlay: nothing to link in the main worktree`) when the target is the main worktree (which `switch` hits on resolve as well as create), and aborts with exit 4 if a non-symlink occupies a destination.
5. **Output & shell handoff**: Machine-consumable paths/lines go to `stdout`; errors go to `stderr` prefixed with `wt:`; banners, warnings, overlay logs (`skip:`/`linked:`), and the `remove` branch hint go to `stderr` unprefixed. `--cd-file` is written (raw bytes, no trailing newline) only by `switch` and `picker`. `shell` runs `env_clear()`, reconstructs `HOME`/`XDG_CONFIG_HOME`/`TERM`/`PATH`/`MISE_*`/`GIT_CONFIG_*`/`WT_SHELL_CHECKOUT`, and replaces the process via `CommandExt::exec`. `verify` runs `just check` in the worktree with remapped `HOME`, real-home `MISE_DATA_DIR`/`MISE_STATE_DIR`, and `GIT_CONFIG_COUNT=1` (`commit.gpgsign=false`) without `env_clear()`.

### Non-Obvious Invariants

- **README usage pin**: `src/main.rs` contains a unit test (`usage_text_matches_the_readme`) asserting that `USAGE` matches the ```` ```text ```` block in `README.md`. Updating CLI usage requires updating both in lockstep.
- **Path-key & home-repo rules**: `path_key` is `"dotfiles"` when `repo_root == home_real`, else the path relative to `$HOME` with `/` replaced by `-` (repos outside `$HOME` fail `strip_prefix` and get a leading `-`). Dotfiles worktrees root at `${DOTFILES_WT_ROOT:-$HOME/.worktrees/dotfiles}`. Creating a worktree in the `$HOME` repo without `--allow-home` exits 4 (`home_repo_guard`), though resolving an already-registered dotfiles worktree succeeds.
- **Path traversal safety**: Never call `Path::join` directly on branch names or overlay manifest lines; always go through `repo::safe_relative` / `repo::join_safe`, which strip `..`, root, and prefix components.
- **Action-name collision**: Only exact matches in `ACTIONS` are verbs; a branch named `list` requires `wt switch list`. Because `picker` is not in `ACTIONS`, `wt picker` switches to branch `picker`.
- **Branch preservation**: `wt remove` never deletes the git branch; it refuses the main worktree or a worktree containing cwd (exit 4) and prints a `git -C <root> branch -d <branch>` hint to `stderr`.

## Key Directories

- `src/`: Binary crate source (`main.rs`, `repo.rs`, `actions.rs`, `overlay.rs`).
- `tests/`: Integration test binaries (`worktree.rs`, `overlay.rs`, `shell.rs`, `version.rs`) plus shared test harness `tests/common/mod.rs`.
- `.github/workflows/`: CI (`ci.yml`) and tag-triggered release packaging (`release.yml`).

There are no `docs/`, `scripts/`, `benches/`, or `examples/` directories; all user documentation lives in `README.md`.

## Development Commands

| Task | Command | Notes |
| --- | --- | --- |
| Install pinned tools | `just deps` | Runs `mise install` (`just` + `rust`) |
| Debug build | `just build` | `cargo build --locked` |
| Release build | `just build-release` | `cargo build --release --locked` → `target/release/wt` |
| Run full test suite | `just test` / `just check` | `cargo test --locked` (requires `git` and `zsh` on `PATH`) |
| Run one integration file | `cargo test --locked --test worktree` | Files: `worktree`, `overlay`, `shell`, `version` |
| Run README usage unit test | `cargo test --locked --bin wt usage_text_matches_the_readme` | Verifies `USAGE` vs `README.md` |
| Run single test by name | `cargo test --locked slashed_branch` | Append `-- --nocapture` to inspect output |
| Format / lint (manual) | `cargo fmt` / `cargo clippy` | Not wired into `justfile` or CI |

Release flow: run `just release <version>` from a clean `main` main worktree (needs `gh` auth). It guards against published versions, bumps `Cargo.toml`/`Cargo.lock`, runs `just check`, commits `build: set version <version>`, creates the annotated tag `v<version>` (`wt <version>`), and atomically pushes `main` and the tag. `.github/workflows/release.yml` builds and publishes tarballs + `SHA256SUMS` without running tests.

## Code Conventions & Common Patterns

- **Error handling**: No `anyhow`/`thiserror`. Functions return `Result<T, i32>` where the `Err` value is the process exit code. Print a `wt: ...` diagnostic to `stderr` at the failure site and propagate with `?`; `main()` converts `Err(code)` via `ExitCode::from(code as u8)`. Exit code contract: `0` success, `1` I/O/spawn/git failure, `2` usage or missing `fzf`, `3` no registered worktree for branch, `4` refused, conflict, guard, or a failed mutating step (`git fetch`, `git worktree remove`, overlay I/O) and not-a-git-repo errors from `repo_root`. Subprocess exit codes from `worktree_add` and `verify` pass through via `.code().unwrap_or(1)`.
- **Subprocess invocations**: Synchronous `std::process::Command::new("git").arg("-C").arg(dir).args([...])` almost always (branchless `overlay` runs `git rev-parse --show-toplevel` without `-C`, so the target worktree comes from the process cwd, while the link root and path-key still honor `--repo`) with `.output()` for captured stdout or `.status()` for inherited stdio. Avoid shell interpolation (only `$WT_SHELL` is split via `split_whitespace()`).
- **Concurrency & state**: Strictly synchronous, single-threaded, no `async`, no logging/tracing crates, no `unsafe`, no globals/statics in `src/` beyond `const` tables (`USAGE`, `ACTIONS`, `ANCESTOR_FILES`).
- **Dependency injection**: No traits or mock objects. Pass `home_real: &Path`, `repo_root: &Path`, and `Option<&Path>` flags (`repo`, `cd_file`) explicitly; control runtime behavior via environment variables (`HOME`, `DOTFILES_WT_ROOT`, `WT_OVERLAY_DIR`, `WT_SHELL`, `PATH`, `TERM`).
- **Naming**: Action handlers are `cmd_<verb>` in `src/actions.rs`; git/path helpers use descriptive snake_case (`find_registered`, `main_worktree`, `worktree_prune`, `do_switch_or_create`, `apply_overlay_for`, `home_repo_guard`).
- **Platform assumptions**: Directly uses `std::os::unix::fs::symlink` (`src/overlay.rs`) and `std::os::unix::process::CommandExt` (`src/actions.rs`) without Windows fallbacks.
- **Formatting & lints**: Standard 4-space rustfmt style; no `rustfmt.toml`, `clippy.toml`, or `[lints]` table exists. Only `#![allow(dead_code)]` appears in `tests/common/mod.rs`.

## Important Files

- `src/main.rs`: Entry point, `USAGE`, `ACTIONS`, `Args`, `parse_args`, and `usage_text_matches_the_readme` unit test.
- `src/repo.rs`: `$HOME` canonicalization, `repo_root`, `path_key`, `safe_relative`/`join_safe`, `wt_path`, porcelain worktree parser, and `worktree_prune`.
- `src/actions.rs`: `dispatch`, all `cmd_*` handlers, `do_switch_or_create`, git wrappers, `--cd-file` writer, dotfiles banners/guards, and `shell`/`verify` environment setup.
- `src/overlay.rs`: Overlay manifest discovery (`manifest_path`), parsing (`parse_manifest`), and symlink application (`apply`).
- `Cargo.toml` / `Cargo.lock`: Zero-dependency manifest, single-package `[workspace]`, optimized release profile (`lto = true`, `codegen-units = 1`, `panic = "abort"`, `strip = true`).
- `mise.toml` / `justfile`: Pinned toolchain (`rust 1.99.1`, `just 1.59.0`) and task recipes.
- `README.md`: Authoritative CLI spec, exit code table, environment variables, and pinned `USAGE` block.
- `.github/workflows/ci.yml`: Runs `just check` on `macos-15`, `ubuntu-24.04`, and `ubuntu-24.04-arm` (installs `zsh` on Linux).

## Runtime/Tooling Preferences

- **Toolchain manager**: `mise` (`mise.toml`) pins `rust = "1.99.1"` (with `llvm-tools` component, currently unused) and `just = "1.59.0"`. No `rust-toolchain.toml` or declared MSRV (`rust-version`) exists; use `mise` so local runs match CI.
- **Zero external crates**: Keep `Cargo.toml` dependency-free unless there is a compelling reason to change the repo's design; always build and test with `--locked`.
- **Target platforms**: macOS and Linux (the code uses Unix-only std APIs, so Windows is unsupported). CPU architectures are not an argument or `just` recipe: the target matrix lives in `.github/workflows/release.yml` (release builds) and `.github/workflows/ci.yml` (tests).
- **Runtime prerequisites**: `git` (always), `zsh` (fallback for `wt shell` and required by `tests/shell.rs`), `fzf` (required only for no-arg picker), and `just` (invoked by `wt verify` and dev workflows).

## Testing & QA

- **Framework**: Built-in `cargo test` only (`#[test]`, `assert!`, `assert_eq!`, `std::process::Command`, `env!("CARGO_BIN_EXE_wt")`). No `assert_cmd`, `tempfile`, `insta`, `nextest`, or coverage tooling is configured.
- **Suite layout**: 1 unit test in `src/main.rs` plus 28 integration tests across `tests/worktree.rs` (18), `tests/overlay.rs` (6), `tests/shell.rs` (2), and `tests/version.rs` (2).
- **Test harness (`tests/common/mod.rs`)**:
  - `fixture()` builds an isolated bare remote, seed repo, clone, pushed slashed branch (`ben/dxo-204/codex-attribution`), and empty `fake_home` under a canonicalized temp dir (`wt-test-<pid>-<counter>-<label>`).
  - `init_dotfiles_home(&fake_home)` turns `fake_home` into a git repo to test `--allow-home` and dotfiles paths.
  - `wt_cmd(home)` runs the compiled `wt` binary with `env_clear()`, setting only `HOME` and `PATH` so host `WT_*` variables and global git config never leak into `wt`.
- **Known test pitfalls & gaps**:
  - `Fixture` has no `Drop` implementation, so `wt-test-*` directories remain in `$TMPDIR`.
  - Setup `git` calls inside `fixture()` inherit the host environment (e.g., global `commit.gpgsign=true` may affect fixture commits).
  - `tests/shell.rs` requires a real `zsh` binary and seeds `.zshrc` with `exit` so non-TTY interactive `zsh -i` terminates cleanly.
  - `tests/worktree.rs` fakes `fzf` by placing a small script ahead of `PATH`.
  - Current coverage gaps (untested areas to cover when editing them): `verify`, `remove --force`, `--help`, overlay `default` fallback and comment/blank-line parsing, `DOTFILES_WT_ROOT`, picker stdout parsing, and `MISE_*`/`GIT_CONFIG_*` env vars in `shell`.
