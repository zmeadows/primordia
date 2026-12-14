# Dependency review

Run manually when explicitly requested. From the repository root, record the
date, `git rev-parse HEAD`, `git status --short`, and versions of Rust, Cargo,
Trunk, cargo-audit and cargo-deny. Review `Cargo.toml`, `Cargo.lock` and the
previous review if available.

## Security and maintenance

Keep advisory fetching enabled. To cover transitive unmaintained and unsound
crates, save this configuration in a temporary TOML file outside the repository
and set `review_config` to its path.

```toml
[advisories]
unmaintained = "all"
unsound = "all"
```

```bash
cargo audit --file Cargo.lock
cargo deny --locked --config "$review_config" -L info check advisories bans sources
```

Confirm the logged config path and record each tool's refreshed advisory
database revision and date. Check for ignores, target filters and disabled
warnings or yank checks. Cargo-deny uses local registry index data for yanks.
Flag stale or unavailable data. A clean audit covers known advisories in its
checked scope. Check relevant upstream safety and correctness fixes beyond
RustSec. Consolidate overlapping findings by advisory and version.
Assess exposure from dependency paths, enabled features and affected behavior.
[RustSec](https://rustsec.org/) ·
[cargo-deny advisories](https://embarkstudios.github.io/cargo-deny/checks/advisories/cfg.html)

Review build-host tooling separately from application crates. Record the version
and provenance of external executables used locally or in CI, especially Trunk
and the wasm-bindgen CLI. Use `cargo audit bin` on relevant Rust binaries.
Supplement incomplete recovery with published tool lockfiles where available.
Mark lockfile findings whose presence in the executable is unverified. Scale
follow-up to exposure and severity.

## Dependency graph and sources

```bash
cargo tree --locked --target all
cargo tree --locked --target all --duplicates
```

Check lockfile sources and trace noteworthy crates with
`-e features -i crate@version`. Record the target triple and enabled features for
each graph. For each supported target and shipped feature set, compare
`-e normal,no-proc-macro` (runtime candidates), `-e normal` (includes proc macros),
`-e normal,build` and `-e normal,build,dev`. Count unique package identities and
distinguish supported paths from other targets and lockfile-only entries. Judge
duplication and enabled features by their effects on builds, distribution and
maintenance. [Cargo tree](https://doc.rust-lang.org/cargo/commands/cargo-tree.html)

## Licensing

Inventory with `cargo deny --locked list`. Preserve full SPDX expressions from
package metadata, including alternatives (`OR`) and cumulative terms (`AND`).
Check license and notice files where obligations are unclear. When dependency
changes affect bundled assets, inspect the artifacts and the assets' own license
files, especially for proprietary distribution. Distinguish licenses for shipped
native and browser artifacts from build-only use. Flag unresolved obligations.
Leave policy for explicit approval.
[Cargo-deny list](https://embarkstudios.github.io/cargo-deny/cli/list.html)

## Updates and results

Use `cargo update --dry-run` for compatible lockfile candidates. Check official
release information for direct and important transitive crates, Rust and browser
tools. Identify manifest or pin changes and verify compatibility across eframe,
egui, wgpu and browser tooling. Recommend upgrades for concrete benefits.
[Cargo update](https://doc.rust-lang.org/cargo/commands/cargo-update.html)

Classify findings as actionable, optional or requiring no action. Record affected
versions, dependency paths, evidence, proposed remedies, urgency and coverage
gaps under `~/AgentData/primordia/dependency-review/YYYY-MM-DD/`. Retain concise
evidence and record the final Git status. Obtain explicit approval before
changing dependencies, features, pins or policy.
