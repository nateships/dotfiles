#!/bin/bash
# Run the repository checks.
# Usage: .github/scripts/check.sh
# Exit status: 0 when all checks pass, 1 when one or more checks fail.
# Necessary tools: bash, git, jq, chezmoi, zsh.
#
# Each check enforces a rule that this repository relies on.
# When a check fails, the message tells you the rule and the correction.

set -u
cd "$(dirname "$0")/../.." || exit 1
repo="$PWD"

fails=0
fail() { echo "FAIL: $*" >&2; fails=$((fails + 1)); }
ok() { echo "ok:   $*"; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/home"

# chezmoi gets the template data from a config file. Use a temporary config,
# destination and state file, so that the checks do not depend on the machine
# and do not change it.
printf '[data]\nname = "Check User"\nemail = "check@example.com"\n' > "$tmp/chezmoi.toml"
cm() {
    chezmoi --source "$repo" --config "$tmp/chezmoi.toml" --destination "$tmp/home" \
        --persistent-state "$tmp/state.boltdb" "$@" 2> "$tmp/stderr" || { cat "$tmp/stderr" >&2; return 1; }
}

# List the files of the repository: tracked files, and new files that git does
# not ignore. Thus a check also sees a file before 'git add'.
files() { git ls-files --cached --others --exclude-standard "$@"; }

# ---------------------------------------------------------------------------
# 1. Package list.
# ---------------------------------------------------------------------------
yaml=".chezmoidata/packages.yaml"
if pkgs="$(cm execute-template '{{ .packages.brews | toJson }}')"; then
    if [ "$(jq -c 'keys' <<< "$pkgs")" = '["casks","formulae","tap"]' ]; then
        ok "packages.yaml has the lists tap, formulae and casks"
    else
        fail "$yaml: packages.brews must have the lists tap, formulae and casks, and no other key."
    fi
    for list in tap formulae casks; do
        if ! jq -r --arg l "$list" '.[$l][]' <<< "$pkgs" > "$tmp/$list.txt"; then
            fail "$yaml: packages.brews.$list must be a list of strings."
            continue
        fi
        dups="$(LC_ALL=C sort "$tmp/$list.txt" | uniq -d | tr '\n' ' ')"
        if [ -n "$dups" ]; then
            fail "$yaml: $list has an entry more than one time: $dups"
        elif ! LC_ALL=C sort -c "$tmp/$list.txt" 2> /dev/null; then
            fail "$yaml: keep $list in alphabetical order (LC_ALL=C sort)."
        else
            ok "$list is in alphabetical order and has no duplicates"
        fi
    done
else
    fail "$yaml: chezmoi cannot read the package data."
fi
# brew-diff reads the names between double quotation marks.
bad="$(grep -n -E '^[[:space:]]*-' "$yaml" | grep -v -E '^[0-9]+:      - "[^"]+"$' || true)"
if [ -n "$bad" ]; then
    fail "$yaml: write each entry as '      - \"name\"' (6 spaces, double quotation marks). brew-diff reads this format. Incorrect lines: $bad"
else
    ok "each package entry has the format that brew-diff reads"
fi

# ---------------------------------------------------------------------------
# 2. Claude settings: only the managed keys go into this public repository.
# ---------------------------------------------------------------------------
cdir="private_dot_claude"
managed="$cdir/.settings.managed.json"
capture="dot_local/bin/executable_claude-settings-capture"
if [ -f "$cdir/modify_settings.json.tmpl" ]; then
    ok "the modify script for ~/.claude/settings.json is there"
else
    fail "$cdir/modify_settings.json.tmpl is missing. chezmoi must make ~/.claude/settings.json with this merge script."
fi
plain="$(find "$cdir" -maxdepth 1 -name '*settings.json*' ! -name 'modify_*' ! -name '.settings.managed.json' | tr '\n' ' ')"
if [ -n "$plain" ]; then
    fail "$plain: do not add ~/.claude/settings.json as a plain file ('chezmoi add' does this). It replaces the merge script and publishes machine-only keys. Remove the file. To copy live changes, run claude-settings-capture."
else
    ok "no plain copy of the Claude settings"
fi

# The capture script defines the set of managed keys. Run it on a sample file
# that also has machine-only keys, then compare the key paths.
mkdir -p "$tmp/cap/home/.claude" "$tmp/cap/src/$cdir"
cat > "$tmp/cap/home/.claude/settings.json" << 'JSON'
{
  "env": {"A": "1"},
  "attribution": {"commit": ""},
  "permissions": {"defaultMode": "auto", "allow": ["Bash(machine-only:*)"]},
  "hooks": {},
  "statusLine": {"type": "command", "command": "x"},
  "worktree": {},
  "model": "machine-only",
  "enabledPlugins": {"machine-only": true}
}
JSON
if HOME="$tmp/cap/home" CHEZMOI_SOURCE_DIR="$tmp/cap/src" sh "$capture" \
    && jq -r 'keys[] as $k | if $k == "permissions" then (.permissions | keys[] | "permissions." + .) else $k end' \
        "$tmp/cap/src/$managed" | LC_ALL=C sort > "$tmp/allowed.txt"; then
    if jq -r 'keys[] as $k | if $k == "permissions" then (.permissions | keys[] | "permissions." + .) else $k end' \
        "$managed" | LC_ALL=C sort > "$tmp/actual.txt"; then
        extra="$(comm -13 "$tmp/allowed.txt" "$tmp/actual.txt" | tr '\n' ' ')"
        if [ -n "$extra" ]; then
            fail "$managed has machine-only keys: $extra. These keys stay in the live ~/.claude/settings.json and out of this public repository. Remove them. The managed keys are: $(tr '\n' ' ' < "$tmp/allowed.txt"). To copy live changes of the managed keys, run claude-settings-capture."
        else
            ok "the managed Claude settings have only the managed keys"
        fi
    else
        fail "$managed is not valid JSON."
    fi
else
    fail "$capture did not run on the sample settings."
fi

# The merge must keep the machine-only keys of the live file and must use the
# managed values for the managed keys.
if cm execute-template < "$cdir/modify_settings.json.tmpl" > "$tmp/modify.sh" \
    && sh "$tmp/modify.sh" < "$tmp/cap/home/.claude/settings.json" > "$tmp/merged.json"; then
    if [ "$(jq -r '.model' "$tmp/merged.json")" = "machine-only" ] \
        && [ "$(jq -c '.permissions.allow' "$tmp/merged.json")" = '["Bash(machine-only:*)"]' ] \
        && jq -e --slurpfile m "$managed" '. * $m[0] == .' "$tmp/merged.json" > /dev/null; then
        ok "the settings merge keeps machine-only keys and applies managed keys"
    else
        fail "$cdir/modify_settings.json.tmpl: the merge must keep the machine-only keys of the live file and must apply the managed keys."
    fi
else
    fail "$cdir/modify_settings.json.tmpl did not render or did not run."
fi

# ---------------------------------------------------------------------------
# 3. No secret in a file of the repository.
# ---------------------------------------------------------------------------
secret_re='xox[abeoprs]-[A-Za-z0-9-]{10,}|-----BEGIN [A-Z ]*PRIVATE KEY-----|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|sk-ant-[A-Za-z0-9_-]{20,}'
hits="$(files -z | xargs -0 grep -I -n -E -e "$secret_re" 2> /dev/null | cut -c1-80 || true)"
if [ -n "$hits" ]; then
    fail "a file has a secret. Read the secret in a template (keyring or onepasswordRead), as dot_config/slack_status/private_config.tmpl does. Location: $hits"
else
    ok "no secret pattern in the files"
fi

# ---------------------------------------------------------------------------
# 4. Templates render, and scripts have correct shell syntax.
# ---------------------------------------------------------------------------
syntax() { # syntax <file with the script text> <name for messages>
    case "$(head -1 "$1")" in
        *zsh*) zsh -n "$1" ;;
        *bash*) bash -n "$1" ;;
        '#!'*sh*) sh -n "$1" ;;
        *) return 0 ;;
    esac || fail "$2: shell syntax error."
}
n=0
while IFS= read -r f; do
    case "$f" in
        .chezmoi.toml.tmpl) continue ;; # Uses prompt functions. Only 'chezmoi init' can render it.
    esac
    out="$tmp/render.$n"
    n=$((n + 1))
    case "$f" in
        *.tmpl)
            # A template that reads a secret needs the keychain or 1Password. Do not render it here.
            if grep -q -E 'keyring|onepasswordRead' "$f"; then continue; fi
            if ! cm execute-template < "$f" > "$out"; then
                fail "$f: the template does not render."
                continue
            fi
            ;;
        *) cp "$f" "$out" ;;
    esac
    case "$f" in
        .chezmoiscripts/* | */executable_* | */modify_*) syntax "$out" "$f" ;;
    esac
done < <(files | grep -E '\.tmpl$|^\.chezmoiscripts/|/executable_')
ok "templates render and scripts have correct shell syntax ($n files)"

# ---------------------------------------------------------------------------
# 5. Script order. sudo in a script needs Touch ID, because chezmoi gives
#    scripts no terminal. Thus the Touch ID script must run first.
# ---------------------------------------------------------------------------
first="$(files .chezmoiscripts | sed -n 's|^.chezmoiscripts/run_once_before_||p' | LC_ALL=C sort | head -1)"
if [ "$first" = "enable-touchid-sudo.sh.tmpl" ]; then
    ok "the Touch ID script is the first run_once_before script"
else
    fail ".chezmoiscripts: enable-touchid-sudo must be first in alphabetical order of the run_once_before scripts. The first is: $first"
fi

# ---------------------------------------------------------------------------
# 6. chezmoi targets.
# ---------------------------------------------------------------------------
if cm managed --path-style absolute > "$tmp/managed.txt"; then
    for f in CLAUDE.md README.md; do
        if grep -q -x -F "$tmp/home/$f" "$tmp/managed.txt"; then
            fail "$f is a chezmoi target. Add it to .chezmoiignore, because it is for this repository only."
        fi
    done
    ok "repository-only files are not chezmoi targets"

    # A managed git config must include only files that chezmoi manages, or a
    # machine-only *.local file. git ignores a missing include and gives no error.
    check_includes() { # check_includes <file with the git config text> <target path of the config>
        git config --file "$1" --get-all include.path 2> /dev/null | while IFS= read -r p; do
            case "$p" in
                *.local) continue ;;
                "~/"*) abs="$tmp/home/${p#\~/}" ;;
                /*) abs="$p" ;;
                *) abs="$(dirname "$2")/$p" ;;
            esac
            grep -q -x -F "$abs" "$tmp/managed.txt" || echo "$p"
        done
    }
    cm execute-template < dot_config/git/config.tmpl > "$tmp/gitconfig" || fail "dot_config/git/config.tmpl does not render."
    missing="$(check_includes "$tmp/gitconfig" "$tmp/home/.config/git/config")$(check_includes "$cdir/gitconfig-agent" "$tmp/home/.claude/gitconfig-agent")"
    if [ -n "$missing" ]; then
        fail "a managed git config includes '$missing', which chezmoi does not manage. Include a managed target, or a machine-only file with the suffix .local."
    else
        ok "git config includes point to managed targets or to *.local files"
    fi
else
    fail "chezmoi cannot list the managed targets."
fi

# ---------------------------------------------------------------------------
# 7. CLAUDE.md names only paths that are in the repository.
# ---------------------------------------------------------------------------
stale="$(grep -o '`[^` ]*`' CLAUDE.md | tr -d '`' | grep -E '^(\.chezmoi|\.github/|\.gitignore$|dot_|private_|empty_)' | grep -v -E '[*<]|_X$' | sort -u | while IFS= read -r p; do [ -e "$p" ] || printf '%s ' "$p"; done)"
if [ -n "$stale" ]; then
    fail "CLAUDE.md names paths that are not in the repository: $stale. Correct or remove them."
else
    ok "each repository path in CLAUDE.md is there"
fi

echo
if [ "$fails" -gt 0 ]; then
    echo "$fails check(s) failed." >&2
    exit 1
fi
echo "All checks passed."
