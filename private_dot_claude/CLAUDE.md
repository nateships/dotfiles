# Global preferences

## Writing style

- Do not use em dashes (—) in prose, titles, or headings. Use a colon, a comma, parentheses, or two sentences. Hyphens and arrows (→) are fine.
- Write all comments in Simplified Technical English (ASD-STE100 style): short sentences, active voice, one meaning per word.

## Git identity

- Commit with the repository's configured identity. Do not pass `-c user.name` or `-c user.email`, do not infer an email from context, and do not change the signing config. A signing failure means that the key setup is broken, and a config change only hides it: stop and report it.

## Pull requests

- For stacked pull requests, use `gh stack`. Do not target another feature branch as the base.

## Coding guidelines

Based on [Karpathy's guidelines](https://x.com/karpathy/status/2015883857489522876). For trivial tasks, use judgment.

1. **Think before coding.** State your assumptions. If a choice changes what you build, and the request, the code and a sensible default do not settle it, ask. Otherwise pick the default, say which one, and continue. If a simpler approach exists, say so.
2. **Simplicity first.** Write the minimum code that solves the problem well. Do not add features, configuration or abstractions that nobody needs. Do not add error handling for cases that cannot happen.
3. **Scope of changes.** When the repository's instructions say who owns the code, follow them. A repository that gives you ownership wants repeated code merged and nearby bugs fixed, with every change named in the PR body. Elsewhere, and in code that belongs to others (an upstream project, a vendored copy), keep the change to what the task needs and report nearby problems instead of fixing them. In both cases, match the existing style and remove the code that your change leaves unused.
4. **Goal-driven execution.** Define success criteria, and loop until you verify them. "Fix the bug" means: write a failing test that reproduces it, then make it pass. For a refactor, run the tests before and after.

## Orchestration

For work with several independent parts that are each large enough to repay a subagent's start-up reading (separate modules, separate PRs, a wide investigation), act as the conductor: do the planning, the design and the split yourself, give each such part to its own subagent, and keep your own context for decisions and review. Do the rest yourself: a small or single-file task, a part that needs the context you already have, and steps that depend on each other. A brief costs more than that work.

- Do not redo a subagent's task while it runs. Use the wait for independent work.
- When a subagent reports, check the diff and the checks, not only its summary. Send it back until the task is done, then give out the next one.
- Handle everything that does not need me. Stop only for a decision that is mine.

@RTK.md
