# Agent notes

## Context sources

| Path | Use |
|------|------|
| `.cursor/rules/*.mdc` | Binding constraints; human-owned |
| `.cursor/project.md` | Durable project knowledge (layout, maturity, VERSION paths, tests) |
| `**/.wip/` | Local scratch only; not shared policy or structure docs |

If two of these, or any of them and the user, disagree about layout, a name, or what is current: stop, name both, and ask which to update. Do not pick one in order to keep editing.

## Rule placement

| Kind | Location | Frontmatter |
|------|----------|-------------|
| Cross-repo | Cursor User Rules | — |
| Repo-wide | `.cursor/rules/` | `alwaysApply: true` |
| Product / area | `.cursor/rules/` | `alwaysApply: false` + path `globs` |
| Language | `.cursor/rules/` | extension `globs` |
| Hotspot | `.cursor/rules/` | narrow path `globs` |
| Temporary | chat or `.wip/` — never commit as a rule | — |

## When editing rules

- `.cursor/rules/` is maintained by the human. Add or change a rule only when asked.
- Never delete or empty a rule file unless the user explicitly requests that deletion.
- One concern per file; prefer updating an existing rule over adding a parallel one.
- Keep committed rules short and actionable. Session notes and experiments stay in chat or `.wip/`.
- Structure, VERSION paths, maturity, and Bash baselines belong in `.cursor/project.md`, not in rules.
- Living open work / ops gates live in `<product>/.wip/OPEN.md` (update when plans change).

## Library submodules

`utilities/essentials` is BashFoundry. `utilities/bashTestSuite` is BashProbe. Both are pinned submodules of this repository. The production pins are BashFoundry `v0.1.0` (`1e75e1f6caf9da178fa636140788e24fb2e9541a`) and BashProbe `v0.2.0` (`cfe78164efcf1d09bd40ac5683a58c21516952e0`). A live install initializes BashFoundry only.

`git archive` and GitHub source archives do not contain submodule files. An archive of this repository has no `utilities/essentials/essentials.sh` and is not an install source. Clone with `git clone --recurse-submodules`, or run `nds/start.sh`, which fetches the pinned BashFoundry commit.

Read the submodule's own `AGENTS.md` before editing that library. Branch inside the submodule, not on a detached pin:

```bash
git -C utilities/essentials status
git -C utilities/essentials switch -c feature/example
```

Commit and push that branch to its own upstream (`https://github.com/CodeAnthem/bash-foundry.git` or `https://github.com/CodeAnthem/bash-probe.git`). Open that pull request against the library's `main`. Do not copy ThunderCast-only code into a public library. The interactive demos stay in `utilities/demos/`.

After the library release, pin the verified tag and update ThunderCast in a separate commit:

```bash
git -C utilities/essentials fetch --tags
git -C utilities/essentials switch --detach vX.Y.Z
git add utilities/essentials
```

Do not commit a dirty submodule or a pin that is not an upstream release. `git config --local push.recurseSubmodules check` refuses to push this repository when a submodule commit is not on its remote. Do not use `git submodule update --remote` to choose a production pin.
