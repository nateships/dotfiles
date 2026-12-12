# CLAUDE.md

chezmoi source directory for macOS dotfiles. The repo is public: keep secrets, employer details and machine-only data out of it.

- Run `.github/scripts/check.sh` before you finish a change. It must pass. Its failure messages give the rule and the correction.
- `chezmoi diff` opens the Meld GUI, not terminal output. Use `chezmoi diff --use-builtin-diff` or `chezmoi status`.
- A full `chezmoi apply` runs all scripts, which includes `brew update && brew upgrade`. `chezmoi apply <target>` applies one target and runs no script.
