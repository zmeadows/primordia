run:
    cargo run --release --locked

run-debug:
    cargo run --locked

run-web:
    trunk serve --locked

build:
    cargo build --release --locked

build-debug:
    cargo build --locked

build-web:
    trunk build --release --locked

check:
    cargo fmt --all --check
    cargo clippy --locked --all-targets -- -D warnings
    cargo clippy --locked --test gpu -- -D warnings
    cargo clippy --locked --target wasm32-unknown-unknown --lib --bins -- -D warnings

test:
    cargo test --locked

test-gpu:
    cargo test --locked --lib rds::render::tests -- --ignored --nocapture --test-threads=1
    cargo test --locked --test gpu -- --nocapture --test-threads=1

fmt:
    cargo fmt --all

clean:
    trunk clean --cargo
