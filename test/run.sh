#!/usr/bin/env bash
# Renders every test/cases/<name>/main.ct with ct and compares the output with
# expected.yaml, or checks that it fails with every line of expected-error.txt.
# Then renders every ```ts block of README.md with the files of test/readme;
# a ```ts block followed by a ```text block must fail with every line of it.
# The cases import the library as the package github.com/devticon/ct@v0.0.0-test,
# the way users do: only then does an error point at main.ct and not into the
# library. values.json is optional in a case.
# UPDATE=1 rewrites the expected.yaml files.
# Needs ct on PATH, and network to fetch cloudticon/k8s, cloudticon/k8s-factories
# and cloudticon/crds when the user's package cache does not have them.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
command -v ct >/dev/null || { echo "ct not found on PATH" >&2; exit 1; }
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT

# The cases run on a temporary package cache, filled from the user's one.
user_cache="${CT_CACHE_DIR:-$HOME/.ct/cache}"
export CT_CACHE_DIR="$work/cache"
mkdir -p "$CT_CACHE_DIR"
for pkg in github.com/cloudticon/{k8s,k8s-factories,crds}; do
  for src in "$user_cache/$pkg"@v* "$user_cache/$pkg"/*@v*; do
    [[ -d "$src" ]] || continue
    dest="$CT_CACHE_DIR/${src#"$user_cache"/}"
    mkdir -p "$dest" && cp -r "$src"/. "$dest/"
  done
done
# README.md imports @master: this checkout stands in for it.
for version in v0.0.0-test master; do
  lib="$CT_CACHE_DIR/github.com/devticon/ct@$version"
  mkdir -p "$lib" && cp -r "$root"/*.ct "$root"/*-cloudticon-com "$lib/"
done

fail=0
check_error() { # <name> <exit code> <output> <file with the expected lines>
  local missing="" line
  while IFS= read -r line || [[ -n "$line" ]]; do
    grep -qF -- "$line" <<<"$3" || missing+="  missing: $line"$'\n'
  done < "$4"
  if [[ $2 != 0 && -z "$missing" ]]; then echo "ok   $1 (expected error)"; return; fi
  echo "FAIL $1: expected an error (exit code $2)"; printf '%s' "$missing"; echo "$3"; fail=1
}

for dir in "$root"/test/cases/*/; do
  name="$(basename "$dir")"
  mkdir "$work/$name" && cp "$dir/main.ct" "$work/$name/"
  if [[ -f "$dir/values.json" ]]; then cp "$dir/values.json" "$work/$name/"; else echo '{}' > "$work/$name/values.json"; fi
  rc=0; out="$(ct template test "$work/$name" -n test 2>&1)" || rc=$?
  if [[ -f "$dir/expected-error.txt" ]]; then check_error "$name" "$rc" "$out" "$dir/expected-error.txt"; continue; fi
  if [[ $rc != 0 ]]; then echo "FAIL $name: render failed"; echo "$out"; fail=1; continue; fi
  if [[ "${UPDATE:-}" == 1 ]]; then printf '%s\n' "$out" > "$dir/expected.yaml"; echo "upd  $name"; continue; fi
  if diff -u "$dir/expected.yaml" <(printf '%s\n' "$out"); then echo "ok   $name"; else echo "FAIL $name"; fail=1; fi
done

# README.md: block N goes to readme-N/main.ct, the output it shows to readme-N.txt.
blocks="$(awk -v work="$work" '
  /^```ts$/ { n++; dir = work "/readme-" n; system("mkdir -p " dir); file = dir "/main.ct"; next }
  /^```text$/ && n { file = work "/readme-" n ".txt"; next }
  /^```/ { if (file) close(file); file = ""; next }
  file { print > file }
  END { print n + 0 }
' "$root/README.md")"
[[ "$blocks" != 0 ]] || { echo "FAIL README.md: no ts blocks found"; fail=1; }
for ((n = 1; n <= blocks; n++)); do
  dir="$work/readme-$n"
  cp -r "$root"/test/readme/. "$dir/"
  # An import nothing uses is dropped before it is resolved: use every name.
  if ! grep -q '(' <(sed 's|//.*||' "$dir/main.ct"); then
    names="$(sed 's|//.*||' "$dir/main.ct" | tr '\n' ' ' | sed -n 's/^[^{]*{\([^}]*\)}.*/\1/p')"
    printf 'for (const [name, value] of Object.entries({ %s })) {\n  if (value === undefined) throw new Error(name + " is not exported");\n}\n' "$names" >> "$dir/main.ct"
  fi
  rc=0; out="$(ct template test "$dir" -n test 2>&1)" || rc=$?
  if [[ -f "$dir.txt" ]]; then check_error "README.md block $n" "$rc" "$out" "$dir.txt"; continue; fi
  if [[ $rc == 0 ]]; then echo "ok   README.md block $n"; else echo "FAIL README.md block $n"; echo "$out"; fail=1; fi
done
exit $fail
