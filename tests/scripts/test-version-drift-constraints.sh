#!/usr/bin/env bash
# test-version-drift-constraints.sh: offline, table-driven test for the
# helpers check-version-drift.sh sources from tests/scripts/lib/constraints.sh:
# provider_records (which provider constraints does a versions.tf declare?),
# constraint_accepts (is a provider's latest release inside the repo's
# constraint?), latest_release (which upstream version or tag is the latest
# release?), aks_release_status (what does endoflife.date say about the
# pinned AKS minor?), aks_classify (is that answer DRIFT, INFO, or
# ERROR?), and the lookup helpers api_get, github_latest_release, and
# pypi_latest_release (is the token kept out of curl's argv, are redirects
# and ~/.curlrc ignored, is a non-200 status reported?) against a stub curl.
# No network, no Terraform. Needs bash and jq.
#
# Usage: tests/scripts/test-version-drift-constraints.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 1
# shellcheck source=lib/constraints.sh
source tests/scripts/lib/constraints.sh

command -v jq >/dev/null || { echo "Required tool missing: jq" >&2; exit 1; }

failures=0
cases=0

fail() {
  echo "FAIL: $1" >&2
  failures=$((failures + 1))
}

# check_constraint <constraint> <version> <expected exit: 0 accepts, 1 rejects, 2 unparseable>
check_constraint() {
  local actual=0
  cases=$((cases + 1))
  constraint_accepts "$1" "$2" || actual=$?
  [[ "$actual" == "$3" ]] || fail "constraint_accepts '$1' '$2' -> $actual, expected $3"
}

# check_latest <name> <expected output, empty for exit 1> <input lines...>
check_latest() {
  local name="$1" expected="$2" actual rc=0
  shift 2
  cases=$((cases + 1))
  actual="$(printf '%s\n' "$@" | latest_release)" || rc=$?
  if [[ -z "$expected" ]]; then
    [[ "$rc" != 0 && -z "$actual" ]] || fail "latest_release ($name) -> '$actual' rc=$rc, expected no output and nonzero exit"
  else
    [[ "$rc" == 0 && "$actual" == "$expected" ]] || fail "latest_release ($name) -> '$actual' rc=$rc, expected '$expected'"
  fi
}

# ── constraint_accepts: this repo's own pins against current releases ─────
check_constraint "~> 3.0" "3.3.0" 0               # kubernetes, random
check_constraint "~> 2.12" "3.3.0" 1              # helm: a major bump is outside
check_constraint "~> 2.12" "2.17.0" 0
check_constraint ">= 5.5.0, < 6.0.0" "5.9.0" 0    # azurerm root and examples
check_constraint ">= 5.5.0, < 6.0.0" "5.4.0" 1
check_constraint ">= 5.5.0, < 6.0.0" "6.0.0" 1    # upper bound is exclusive
check_constraint ">= 4.0, < 6.0.0" "4.81.0" 0     # azurerm in modules/tls-*
check_constraint ">= 4.0, < 6.0.0" "5.9.0" 0
check_constraint ">= 4.39.0, < 5.0.0" "5.9.0" 1   # previous azurerm root pin
check_constraint ">= 4.39.0, < 5.0.0" "4.81.0" 0
check_constraint ">= 4.39.0, < 5.0.0" "4.38.9" 1
check_constraint ">= 4.39.0, < 5.0.0" "5.0.0" 1   # upper bound is exclusive
check_constraint "~> 4.0" "5.9.0" 1               # previous azurerm pin in modules/tls-*
check_constraint ">= 1.14" "1.19.0" 0             # kubectl
check_constraint ">= 1.14" "1.13.9" 1
check_constraint "~> 0.14" "0.14.0" 0             # time
check_constraint "~> 0.14" "0.22.0" 0             # pre-1.0: the minor is free
check_constraint "~> 0.14" "1.0.0" 1
check_constraint "~> 0.14" "0.13.9" 1

# ── ~> precision ──────────────────────────────────────────────────────────
check_constraint "~> 1.2.3" "1.2.9" 0
check_constraint "~> 1.2.3" "1.3.0" 1
check_constraint "~> 1.2.3" "1.2.2" 1
check_constraint "~> 1" "1.99.0" 0
check_constraint "~> 1" "2.0.0" 1
check_constraint "~> 2.12" "2.11.9" 1
check_constraint "~>2.12" "2.12.0" 0              # no space after the operator
check_constraint "  ~>   3.0  " "3.1.0" 0

# ── numeric, not lexical, comparison ──────────────────────────────────────
check_constraint ">= 1.9" "1.10.0" 0
check_constraint "< 1.10" "1.9.0" 0
check_constraint "> 1.0.9" "1.0.10" 0

# ── remaining operators ───────────────────────────────────────────────────
check_constraint "1.2.3" "1.2.3" 0
check_constraint "1.2.3" "1.2.4" 1
check_constraint "= 1.2" "1.2.0" 0                # missing parts count as 0
check_constraint "!= 1.2.3" "1.2.3" 1
check_constraint "!= 1.2.3" "1.2.4" 0
check_constraint "> 1.0.0" "1.0.0" 1
check_constraint "<= 1.0.0" "1.0.0" 0
check_constraint "< 1.0.0" "1.0.0" 1
check_constraint ">= 1.0, != 1.5.0, < 2.0" "1.5.0" 1
check_constraint ">= 1.0, != 1.5.0, < 2.0" "1.6.0" 0

# ── malformed input is exit 2, never a guess ──────────────────────────────
check_constraint "" "1.0.0" 2
check_constraint "   " "1.0.0" 2
check_constraint "~>" "1.0.0" 2
check_constraint ">= 1.x" "1.0.0" 2
check_constraint "1.2.3.4" "1.0.0" 2
check_constraint "latest" "1.0.0" 2
check_constraint ">= 1.0," "1.0.0" 2
check_constraint ">= 1.0,, < 2.0" "1.0.0" 2
check_constraint ">= 1.0, junk" "1.0.0" 2         # a bad part after a good one
check_constraint "=> 1.0" "1.0.0" 2
check_constraint ">= 1.2.0-beta" "1.2.0" 2
check_constraint "~> 6.0" "6.69.0-beta1" 2        # prerelease candidate
check_constraint "~> 6.0" "" 2
check_constraint "~> 6.0" "unknown" 2
check_constraint "~> 6.0" "v6.1.0" 2

# ── latest_release ────────────────────────────────────────────────────────
check_latest "numeric sort" "1.10.0" 1.9.0 1.10.0 1.2.0
check_latest "prerelease above the latest release is ignored" "5.9.0" 5.9.0 5.10.0-beta1 5.8.1 5.10.0-rc.1
check_latest "OCI non-version tags are ignored" "1.15.0" \
  1.14.0 1.11.0-preview.workerpools.1 artifacthub.io 1.15.0 sha256-768f9142e4f7.sig latest
check_latest "GitHub v prefix is stripped" "1.16.5" v1.16.4 v1.16.5 v1.17.0-alpha20261001
check_latest "CRLF line endings" "0.64.0" $'v0.63.0\r' $'v0.64.0\r'
check_latest "two-part versions are not releases" "2.0.0" 2.0.0 2.1
check_latest "nothing qualifies" "" artifacthub.io 1.0.0-rc1 ""

# ── aks_release_status ────────────────────────────────────────────────────
# A trimmed copy of https://endoflife.date/api/v1/products/azure-kubernetes-service
# plus one release listed before its GA date.
AKS_FIXTURE='{"result":{"releases":[
  {"name":"1.37","releaseDate":"2026-11-15","isEol":false,"eolFrom":"2027-11-30"},
  {"name":"1.36","releaseDate":"2026-06-30","isEol":false,"eolFrom":"2027-06-30"},
  {"name":"1.35","releaseDate":"2026-03-15","isEol":false,"eolFrom":"2027-03-31"},
  {"name":"1.34","releaseDate":"2025-11-30","isEol":false,"eolFrom":"2026-11-30"},
  {"name":"1.33","releaseDate":"2025-07-31","isEol":true,"eolFrom":"2026-07-31"},
  {"name":"1.9","releaseDate":"2018-01-01","isEol":true,"eolFrom":"2019-01-01"}
]}}'

# check_aks <name> <pinned> <today> <expected tab-separated line, empty for exit 1> [json]
check_aks() {
  local name="$1" pinned="$2" today="$3" expected="$4" json="${5:-$AKS_FIXTURE}" actual rc=0
  cases=$((cases + 1))
  actual="$(printf '%s' "$json" | aks_release_status "$pinned" "$today")" || rc=$?
  if [[ -z "$expected" ]]; then
    [[ "$rc" != 0 && -z "$actual" ]] || fail "aks_release_status ($name) -> '$actual' rc=$rc, expected no output and nonzero exit"
  else
    [[ "$rc" == 0 && "$actual" == "$expected" ]] || fail "aks_release_status ($name) -> '$actual' rc=$rc, expected '$expected'"
  fi
}

TAB=$'\t'
check_aks "supported pin; a pre-GA release is not the latest" 1.35 2026-10-14 \
  "1.36${TAB}true${TAB}false${TAB}2027-03-31${TAB}168"
check_aks "patch pin resolves to its minor" 1.35.6 2026-10-14 \
  "1.36${TAB}true${TAB}false${TAB}2027-03-31${TAB}168"
check_aks "the latest after its GA date" 1.36 2026-11-15 \
  "1.37${TAB}true${TAB}false${TAB}2027-06-30${TAB}227"
check_aks "pin close to EOL" 1.34 2026-10-14 \
  "1.36${TAB}true${TAB}false${TAB}2026-11-30${TAB}47"
check_aks "EOL pin" 1.33 2026-10-14 \
  "1.36${TAB}true${TAB}true${TAB}2026-07-31${TAB}-75"
check_aks "pin not listed" 1.20 2026-10-14 \
  "1.36${TAB}false${TAB}false${TAB}${TAB}"
check_aks "1.3 is not 1.33" 1.3 2026-10-14 \
  "1.36${TAB}false${TAB}false${TAB}${TAB}"
check_aks "HTML instead of JSON" 1.35 2026-10-14 "" "<html>1.29 1.30 1.31</html>"
check_aks "unexpected JSON shape" 1.35 2026-10-14 "" '{"releases":[]}'

# ── aks_classify ──────────────────────────────────────────────────────────
# check_classify <listed> <is_eol> <days> <expected>, with a 90-day window.
check_classify() {
  local actual
  cases=$((cases + 1))
  actual="$(aks_classify "$1" "$2" "$3" 90)"
  [[ "$actual" == "$4" ]] || fail "aks_classify '$1' '$2' '$3' -> '$actual', expected '$4'"
}
check_classify false false "" unlisted
check_classify true true -75 eol
check_classify true true 30 eol                     # the flag alone is enough
check_classify true false -1 eol                    # the date alone is enough
check_classify true false "" no-eol-date
check_classify true false 0 near-eol                # end of life today
check_classify true false 90 near-eol               # the window is inclusive
check_classify true false 91 supported
check_classify true false 168 supported
check_classify true false 08 near-eol               # leading zero is decimal

# ── provider_records ──────────────────────────────────────────────────────
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# check_records <name> <expected lines, newline separated> <versions.tf body>
check_records() {
  local actual
  cases=$((cases + 1))
  printf '%s\n' "$3" >"$TMP/versions.tf"
  actual="$(provider_records "$TMP/versions.tf")"
  [[ "$actual" == "$2" ]] || fail "provider_records ($1) -> $(printf '%q' "$actual"), expected $(printf '%q' "$2")"
}

check_records "multi-line form, comments with attribute-like text" \
  'azurerm|hashicorp/azurerm|>= 4.39.0, < 5.0.0
helm|hashicorp/helm|~> 2.12' \
  'terraform {
  required_version = ">= 1.13"

  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
      # an old note: version = "~> 3.0", source = "hashicorp/other" }
      version = ">= 4.39.0, < 5.0.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.12"
    }
  }
}'

check_records "one-line entry followed by a multi-line entry" \
  'helm|hashicorp/helm|~> 2.12
random|hashicorp/random|~> 3.0' \
  'terraform {
  required_providers {
    helm = { source = "hashicorp/helm", version = "~> 2.12" }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
  }
}'

check_records "one-line entry, version first, no spaces" \
  'tls|hashicorp/tls|~> 4.0' \
  'terraform {
  required_providers {
    tls={version="~> 4.0",source="hashicorp/tls"}
  }
}'

check_records "closing brace on the version line" \
  'time|hashicorp/time|~> 0.14
kubectl|gavinbunney/kubectl|>= 1.14' \
  'terraform {
  required_providers {
    time = {
      source  = "hashicorp/time"
      version = "~> 0.14" }
    kubectl = {
      source  = "gavinbunney/kubectl"
      version = ">= 1.14"
    }
  }
}'

check_records "missing version stays empty, not borrowed from the next entry" \
  'acme|vancluever/acme|
tls|hashicorp/tls|~> 4.0' \
  'terraform {
  required_providers {
    acme = { source = "vancluever/acme" }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }
}'

check_records "configuration_aliases does not end the entry" \
  'azurerm|hashicorp/azurerm|~> 4.0' \
  'terraform {
  required_providers {
    azurerm = {
      source                = "hashicorp/azurerm"
      configuration_aliases = [azurerm.dns]
      version               = "~> 4.0"
    }
  }
}'

check_records "a provider inside a multi-line block comment is not an entry" \
  'helm|hashicorp/helm|~> 2.12' \
  'terraform {
  required_providers {
    /* retired:
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
    */
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.12"
    }
  }
}'

check_records "inline block comment, trailing # and // comments" \
  'time|hashicorp/time|~> 0.14
tls|hashicorp/tls|~> 4.0' \
  'terraform {
  required_providers {
    time = { /* version = "~> 0.9", */ source = "hashicorp/time", version = "~> 0.14" }
    tls = {
      source  = "hashicorp/tls" # was: source = "hashicorp/other"
      version = "~> 4.0" // was: version = "~> 3.0" }
    }
  }
}'

check_records "a block comment opened and closed around the closing brace" \
  'acme|vancluever/acme|~> 2.16' \
  'terraform {
  required_providers {
    acme = {
      source  = "vancluever/acme"
      version = "~> 2.16" /* pinned for
      DNS-01 */ }
  }
}'

# ── lookup helpers, against a stub curl ───────────────────────────────────
# The stub records its arguments (one per line) and its stdin (lookup()
# supplies /dev/null when nothing is piped). Like real curl, it writes
# STUB_BODY to the -o file (stdout without one, or with -o -) and prints
# STUB_CODE only when asked with -w '%{http_code}', then exits STUB_RC. It
# records in curl.out_kind whether the -o target was an existing regular file
# ("file") or stdout ("stdout"), since only a file is truncated before a
# --retry. A shell function shadows the real curl for every helper call
# below, including inside $(...).
curl() {
  local out=/dev/stdout prev=""
  for arg in "$@"; do
    [[ "$prev" == "-o" ]] && out="$arg"
    prev="$arg"
  done
  [[ "$out" == "-" ]] && out=/dev/stdout
  if [[ "$out" != /dev/stdout && -f "$out" ]]; then
    echo file >"$TMP/curl.out_kind"
  else
    echo stdout >"$TMP/curl.out_kind"
  fi
  printf '%s\n' "$@" >"$TMP/curl.argv"
  cat >"$TMP/curl.stdin"
  printf '%s' "${STUB_BODY:-}" >"$out"
  if argv_pair -w '%{http_code}'; then
    printf '%s' "${STUB_CODE:-200}"
  fi
  return "${STUB_RC:-0}"
}

# lookup <command...>: runs it against the stub in a subshell with GH_TOKEN
# and GITHUB_TOKEN set only from TEST_GH_TOKEN and TEST_GITHUB_TOKEN, so a
# token in the caller's environment cannot leak in; stdout to $TMP/out,
# stderr to $TMP/err.
lookup() {
  (
    unset GH_TOKEN GITHUB_TOKEN
    [[ -z "${TEST_GH_TOKEN:-}" ]] || export GH_TOKEN="$TEST_GH_TOKEN"
    [[ -z "${TEST_GITHUB_TOKEN:-}" ]] || export GITHUB_TOKEN="$TEST_GITHUB_TOKEN"
    "$@"
  ) >"$TMP/out" 2>"$TMP/err" </dev/null
}

# expect <name> <condition>
expect() {
  cases=$((cases + 1))
  eval "$2" || fail "lookup helpers: $1"
}

argv_has() { grep -qx -- "$1" "$TMP/curl.argv"; }

# argv_pair <option> <value>: the option is directly followed by the value.
# Passed through the environment, so awk -v cannot expand escapes in it.
argv_pair() {
  PAIR_OPT="$1" PAIR_VAL="$2" awk '
    prev == ENVIRON["PAIR_OPT"] && $0 == ENVIRON["PAIR_VAL"] { found = 1 }
    { prev = $0 }
    END { exit !found }
  ' "$TMP/curl.argv"
}

# no_redirect: no -L/--location*, alone or in a cluster of short options
# such as -sL.
no_redirect() { ! grep -qE -- '^(-[A-Za-z]*L[A-Za-z]*|--location.*)$' "$TMP/curl.argv"; }

# argv_safe: -q first (curl skips ~/.curlrc only then), no redirect
# following, the body written to a file, and the status write-out the helper
# parses.
argv_safe() {
  [[ "$(head -1 "$TMP/curl.argv")" == "-q" ]] && no_redirect && argv_has -o && argv_pair -w '%{http_code}'
}

STUB_BODY='{"ok":1}' STUB_CODE=200 lookup api_get https://example.invalid/x
expect "api_get prints the body on HTTP 200" '[[ "$(cat "$TMP/out")" == "{\"ok\":1}" ]]'
expect "api_get is silent on stderr on HTTP 200" '[[ ! -s "$TMP/err" ]]'
expect "api_get passes -q first, so ~/.curlrc is ignored" '[[ "$(head -1 "$TMP/curl.argv")" == "-q" ]]'
expect "api_get does not follow redirects" 'no_redirect'
expect "api_get asks curl for the HTTP status" "argv_pair -w '%{http_code}'"
expect "api_get writes the body to a file, so a --retry cannot append to it" \
  'argv_has -o && [[ "$(cat "$TMP/curl.out_kind")" == file ]]'
expect "api_get asks curl for two retries" 'argv_pair --retry 2'

STUB_BODY='' STUB_CODE=301 lookup api_get https://example.invalid/moved
expect "api_get prints nothing on HTTP 301" '[[ ! -s "$TMP/out" ]]'
expect "api_get reports HTTP 301 on stderr" 'grep -qF "note: lookup of https://example.invalid/moved returned HTTP 301" "$TMP/err"'

STUB_BODY='' STUB_CODE=000 STUB_RC=7 lookup api_get https://example.invalid/down
expect "api_get prints nothing on a failed transfer" '[[ ! -s "$TMP/out" ]]'
expect "api_get reports a failed transfer as HTTP none" 'grep -qF "returned HTTP none" "$TMP/err"'

TOKEN_MARKER="tok-$$-marker"
STUB_BODY='{"tag_name":"v1.17.3"}' TEST_GH_TOKEN="$TOKEN_MARKER" lookup github_latest_release hashicorp/terraform
expect "github_latest_release reads tag_name" '[[ "$(cat "$TMP/out")" == "1.17.3" ]]'
expect "the authenticated call keeps -q first, no redirects, and -w" 'argv_safe'
expect "GH_TOKEN is not in curl argv" '! grep -qF "$TOKEN_MARKER" "$TMP/curl.argv"'
expect "the curl config is read from stdin (-K -)" 'argv_pair -K -'
expect "GH_TOKEN reaches curl on stdin as a header" \
  '[[ "$(cat "$TMP/curl.stdin")" == "header = \"Authorization: Bearer $TOKEN_MARKER\"" ]]'
expect "the token is sent to api.github.com" \
  '[[ "$(tail -1 "$TMP/curl.argv")" == "https://api.github.com/repos/hashicorp/terraform/releases/latest" ]]'
expect "the token is not printed" '! grep -qF "$TOKEN_MARKER" "$TMP/out" "$TMP/err"'

STUB_BODY='{"tag_name":"v0.66.0"}' TEST_GITHUB_TOKEN="$TOKEN_MARKER-gh" lookup github_latest_release terraform-linters/tflint
expect "GITHUB_TOKEN is the fallback, on stdin" 'grep -qF "Bearer $TOKEN_MARKER-gh" "$TMP/curl.stdin" && ! grep -qF "$TOKEN_MARKER" "$TMP/curl.argv"'

STUB_BODY='{"tag_name":"v1.17.3"}' lookup github_latest_release hashicorp/terraform
expect "no token: no -K and nothing on stdin" '! argv_has -K && [[ ! -s "$TMP/curl.stdin" ]] && [[ "$(cat "$TMP/out")" == "1.17.3" ]]'
expect "the unauthenticated call keeps -q first, no redirects, and -w" 'argv_safe'

STUB_BODY='{"message":"Bad credentials"}' STUB_CODE=401 lookup github_latest_release hashicorp/terraform
expect "github_latest_release prints nothing on HTTP 401" '[[ ! -s "$TMP/out" ]]'
expect "github_latest_release reports HTTP 401 on stderr" 'grep -qF "returned HTTP 401" "$TMP/err"'

# The weekly workflow sets GH_TOKEN for every lookup, so PyPI must not get it.
STUB_BODY='{"info":{"version":"3.4.14"}}' TEST_GH_TOKEN="$TOKEN_MARKER" lookup pypi_latest_release checkov
expect "pypi_latest_release reads info.version" '[[ "$(cat "$TMP/out")" == "3.4.14" ]]'
expect "pypi_latest_release keeps -q first, no redirects, and -w" 'argv_safe'
expect "pypi_latest_release sends no curl config" '! argv_has -K && [[ ! -s "$TMP/curl.stdin" ]]'
expect "GH_TOKEN never reaches PyPI" '! grep -qF "$TOKEN_MARKER" "$TMP/curl.argv" "$TMP/curl.stdin"'
expect "pypi_latest_release queries PyPI" '[[ "$(tail -1 "$TMP/curl.argv")" == "https://pypi.org/pypi/checkov/json" ]]'
unset -f curl

# The repo's own root versions.tf: every provider, in file order.
cases=$((cases + 1))
actual="$(provider_records versions.tf | cut -d'|' -f1 | tr '\n' ' ')"
[[ "$actual" == "azurerm kubernetes helm random time kubectl " ]] \
  || fail "provider_records (root versions.tf) -> '$actual'"

echo "test-version-drift-constraints.sh: ${cases} case(s), ${failures} failure(s)"
((failures == 0))
