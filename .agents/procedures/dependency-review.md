# Dependency review

Run this procedure manually when explicitly requested. From the repository root,
record the review date, `git rev-parse HEAD`, `git status --short`, and versions
of Rust, Cargo, Trunk, cargo-audit and cargo-deny. Review the existing `Cargo.lock`
alongside `Cargo.toml`. Consult the most recent review if available.

## Security and maintenance

Run `cargo audit --file Cargo.lock` and the cargo-deny checks below for known
vulnerabilities, unmaintained or unsound crates, and yanked releases. Keep advisory
fetching enabled and record the database revision and date each tool used after
refresh. Inspect effective configuration for ignored advisories, target filters
and disabled informational warnings or yank checks. Cargo-deny checks local
registry index data for yanks. Flag stale or unavailable data as a coverage gap.

Cargo-deny defaults to direct dependencies for unmaintained and unsound
advisories. Set the following in a temporary TOML file outside the repository,
document its settings and pass `--config "$review_config"` before `check`, with
`review_config` set to the file path.

```toml
[advisories]
unmaintained = "all"
unsound = "all"
```

Consolidate overlapping findings by advisory and affected version. Assess
affected functionality, enabled features, dependency paths, available fixes and
urgency. A clean audit covers only known advisories within the checked scope.
[RustSec](https://rustsec.org/) ·
[cargo-audit](https://github.com/RustSec/rustsec/tree/main/cargo-audit) ·
[cargo-deny advisories](https://embarkstudios.github.io/cargo-deny/checks/advisories/cfg.html)

## Dependency graph and sources

```bash
cargo tree --locked --target all
cargo tree --locked --target all --duplicates
cargo deny --locked check advisories bans sources
```

Follow up on noteworthy crates and unexpected sources with target-specific
graphs for Linux, Windows, macOS and `wasm32-unknown-unknown`. Trace a crate and
its enabled features using `-e features -i crate@version`. Compare `-e normal`
and `-e normal,build,dev` to identify production, build-time and development
paths for each shipped feature set. Judge duplicates and graph size by concrete
effects on builds, distribution or maintenance. [Cargo tree](https://doc.rust-lang.org/cargo/commands/cargo-tree.html)

## Licensing

Inventory licenses with `cargo deny --locked list`. Check actual license and
notice files where metadata or automated identification leaves material
uncertainty, especially for proprietary distribution. Identify what ships in
native and browser artifacts and distinguish its obligations from development-only
use. Leave license policy for explicit approval. An inventory provides no legal
clearance. [Cargo-deny list](https://embarkstudios.github.io/cargo-deny/cli/list.html)

## Updates and results

Use `cargo update --dry-run` for compatible lockfile candidates. Consult official
release information for direct and important transitive crates, Rust and Trunk.
Identify upgrades requiring manifest or pin changes and check compatibility
across eframe, egui, wgpu and browser tooling. Recommend upgrades for concrete
security, maintenance, compatibility, performance, functionality or simplification
benefits. [Cargo update](https://doc.rust-lang.org/cargo/commands/cargo-update.html)

Classify findings as actionable, optional or requiring no action. Record urgency,
rationale and useful evidence under `~/AgentData/primordia/dependency-review/YYYY-MM-DD/`.
Keep history concise and omit unnecessary raw output. Obtain explicit approval
before changing dependencies, features, toolchain pins or policy.
