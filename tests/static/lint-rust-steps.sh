#!/usr/bin/env bash
# lint-rust : actions épinglées par SHA, toolchain du rust-toolchain.toml de l'appelant, cargo-audit épinglé et vérifié, constats sur un projet déjà téléchargé.
# La garde est rejouée : sans Cargo.toml, sans Cargo.lock ou sans `channel = "X.Y.Z"`, le job échoue avec un message.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

action=.github/actions/lint-rust/action.yml
[ -f "$action" ] || { err "$action absent"; exit "$fail"; }
step() { yq ".runs.steps[] | select($1) | $2" "$action"; }

[[ "$(step '.name == "Setup Rust cache"' .uses)" =~ ^Swatinem/rust-cache@[0-9a-f]{40}$ ]] || err "$action : Setup Rust cache n'est pas Swatinem/rust-cache épinglée par SHA"
[ "$(step '.name == "Setup Rust cache"' '.with."save-if"')" = "\${{ github.ref == 'refs/heads/main' }}" ] || err "$action : le cache doit n'être sauvegardé que sur main"
toolchain=$(step '.name == "Install the Rust toolchain"' .run)
grep -qE '^rustup toolchain install --no-self-update$' <<<"$toolchain" || err "$action : le toolchain ne vient pas du rust-toolchain.toml (rustup toolchain install sans argument)"
install=$(step '.name == "Install cargo-audit, advisory database and dependencies"' .run)
[[ "$(step '.name == "Install cargo-audit, advisory database and dependencies"' .env.CARGO_AUDIT_VERSION)" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || err "$action : cargo-audit sans version X.Y.Z"
[[ "$(step '.name == "Install cargo-audit, advisory database and dependencies"' .env.CARGO_AUDIT_SHA256)" =~ ^[0-9a-f]{64}$ ]] || err "$action : cargo-audit sans SHA256"
grep -qF 'sha256sum -c' <<<"$install" || err "$action : l'archive de cargo-audit n'est pas vérifiée"
grep -qF 'cargo fetch --locked' <<<"$install" || err "$action : les dépendances ne sont pas téléchargées avant les constats"
rust=$(step '.id == "rust"' .run)
grep -qE '^cargo fmt --all --check ' <<<"$rust" || err "$action : l'étape rust ne vérifie pas le format"
grep -qE '^cargo clippy .*--locked --offline -- -D warnings ' <<<"$rust" || err "$action : clippy doit tourner hors ligne sur le lock, warnings refusés"
grep -qE -- '--no-fetch' <<<"$(step '.id == "audit"' .run)" || err "$action : l'audit doit lire la base téléchargée à l'installation (--no-fetch)"

guard=$(step '.name == "Check the Rust project files"' .run)
[ -n "$guard" ] && [ "$guard" != null ] || { err "$action : garde introuvable"; exit "$fail"; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# replay <dossier> : rejoue la garde dans le dossier, rend son code et garde sa sortie dans $work/out.
replay() { local rc=0; (cd "$1" && bash -eo pipefail -c "$guard") >"$work/out" 2>&1 || rc=$?; return "$rc"; }

cp -r tests/fixtures/lint-rust/clean "$work/ok"
replay "$work/ok" || err "garde : refuse la fixture clean : $(cat "$work/out")"

cp -r "$work/ok" "$work/notoolchain" && rm "$work/notoolchain/rust-toolchain.toml"
if replay "$work/notoolchain"; then err "garde : passe sans rust-toolchain.toml"; fi
grep -qF "::error::rust-toolchain.toml doit fixer le toolchain" "$work/out" || err "garde sans rust-toolchain.toml : message absent ($(cat "$work/out"))"

cp -r "$work/ok" "$work/stable" && sed -i 's/^channel = .*/channel = "stable"/' "$work/stable/rust-toolchain.toml"
if replay "$work/stable"; then err "garde : passe avec channel = \"stable\""; fi

cp -r "$work/ok" "$work/nolock" && rm "$work/nolock/Cargo.lock"
if replay "$work/nolock"; then err "garde : passe sans Cargo.lock"; fi
grep -qF "::error::Cargo.lock absent" "$work/out" || err "garde sans Cargo.lock : message absent ($(cat "$work/out"))"

cp -r "$work/ok" "$work/nomanifest" && rm "$work/nomanifest/Cargo.toml"
if replay "$work/nomanifest"; then err "garde : passe sans Cargo.toml"; fi

exit "$fail"
