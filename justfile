[default]
_default:
    @just --list

# Install pinned tools
[group('configuration')]
deps:
    mise install

# Build a debug binary
[group('build')]
build:
    cargo build --locked

# Build an optimized binary at target/release/wt
[group('build')]
build-release:
    cargo build --release --locked

# Run the integration tests (need git and zsh on PATH)
[group('tests')]
test:
    cargo test --locked

# Run every gate
[group('checks')]
check: test

# Bump to <version>, test, commit, tag v<version>, and push to trigger the release workflow
[group('release')]
release version:
    #!/usr/bin/env bash
    set -euo pipefail
    version='{{version}}'
    tag="v${version}"
    fail() { echo "release: $*" >&2; exit 1; }
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "version must be X.Y.Z without a leading v, got '$version'"
    published="$(gh release list --limit 1000 --json tagName --jq '.[].tagName')"
    if grep -qxF "$tag" <<<"$published"; then fail "$tag is already published on GitHub releases"; fi
    [[ "$(git rev-parse --absolute-git-dir)" == "$(git rev-parse --path-format=absolute --git-common-dir)" ]] || fail "run from the main worktree, not a linked worktree"
    [[ "$(git branch --show-current)" == main ]] || fail "check out main first"
    [[ -z "$(git status --porcelain)" ]] || fail "working tree is not clean"
    if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then fail "tag $tag already exists locally"; fi
    git fetch --quiet origin main
    if git ls-remote --exit-code --tags origin "refs/tags/$tag" >/dev/null; then fail "tag $tag already exists on origin"; fi
    [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || fail "main is not in sync with origin/main"
    current="$(sed -n 's/^version = "\(.*\)"$/\1/p' Cargo.toml)"
    if [[ "$current" != "$version" ]]; then
        sed -i.bak "s/^version = \".*\"$/version = \"$version\"/" Cargo.toml
        rm Cargo.toml.bak
        cargo update --workspace
    fi
    just check
    if [[ "$current" != "$version" ]]; then
        git commit --quiet -m "build: set version $version" Cargo.toml Cargo.lock
    fi
    git tag -a "$tag" -m "wt $version"
    git push --atomic origin main "$tag"
    echo "release: pushed $tag; follow the workflow with: gh run watch"
