# Sourced by tools/test.sh and tools/build.sh. Uses the Rust version that
# .tool-versions pins. asdf could not install Rust here, so the pin is
# applied through rustup (decision 2026-12-10-toolchain-asdf-rust-1-97-1).
# An explicit RUSTUP_TOOLCHAIN wins. Prints the rustc version it will use.
pinned="$(awk '$1 == "rust" {print $2}' "$here/.tool-versions" 2>/dev/null)"
if [ -z "${RUSTUP_TOOLCHAIN:-}" ] && [ -n "$pinned" ] && command -v rustup >/dev/null 2>&1; then
  if rustup toolchain list | grep -q "^$pinned"; then
    export RUSTUP_TOOLCHAIN="$pinned"
  else
    echo "warning: .tool-versions pins rust $pinned, which rustup does not have; using the default" >&2
  fi
fi
echo "rust: $(rustc --version)"
