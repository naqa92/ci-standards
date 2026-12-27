# lint-rust

Installe le toolchain fixé par `channel = "X.Y.Z"` dans le `rust-toolchain.toml` de l'appelant, que Renovate fait monter sans configuration (manager `rust-toolchain`). Lance ensuite `cargo fmt --all --check` et `cargo clippy --workspace --all-targets --locked -- -D warnings`, puis cargo-audit sur le `Cargo.lock`. cargo-audit est téléchargé et vérifié par SHA256, et lit les avis écartés dans le `.cargo/audit.toml` du repo. Le cache de compilation (`Swatinem/rust-cache`) n'est sauvegardé que sur `main`. Sans `Cargo.toml`, `Cargo.lock` ou `channel` en version exacte, le job échoue avec un message, même avec `fail-on-findings: false`. Les tests restent dans le dépôt appelant.

| | |
|---|---|
| Inputs | `working-directory` (optionnel, défaut `.`) : dossier du projet Rust (`Cargo.toml`, `Cargo.lock` et `rust-toolchain.toml`) ; `fail-on-findings` (boolean, défaut `true`) : fait échouer le job quand rustfmt, clippy ou l'audit signale un problème. `false` est réservé au self-test, un appelant réel ne le passe jamais |
| Outputs | `findings` : `'true'` si rustfmt, clippy ou l'audit a signalé un problème, sinon `'false'` |
| Secrets | aucun |
| Permissions | `contents: read` |

Exemple (remplacer le SHA et la version par ceux de la dernière release) :

```yaml
name: ci

on:
  pull_request:

permissions: {}

jobs:
  lint-rust:
    permissions:
      contents: read
    uses: naqa92/ci-standards/.github/workflows/lint-rust.yml@be393d3d799f2022899e59a497eba9da3a304ada # v1.0.1
    with:
      working-directory: .
```
