# Trust and verification

NDS runs with **root privileges** (via `sudo` from the **`nixos`** live-ISO user) and can **erase disks**. Do not pipe scripts into `bash` without understanding what they do.

## What runs on your machine

| Step | What happens |
|------|----------------|
| **`nds/start.sh`** | Clones or refreshes this repo under `/tmp/thundercast`, checks out the pinned BashFoundry submodule only, warns about untracked parent files, then runs `nds/src/app/main.sh` |
| **`nds/src/app/main.sh`** | Loads shell libraries, shows the configuration menu, partitions the target disk, and runs `nixos-install` |

This repository contains **no cluster secrets**, no private keys, and no org-specific credentials. LUKS keys are generated at install time; NDS packs them with your config and logs into a zip under `/home/nixos/` (and shows `scp` / `ssh` copy commands with your machine's IP). Copy the package before reboot.

## Verify before you run

1. **Read the entrypoints** — [`nds/start.sh`](../nds/start.sh) and [`nds/src/app/main.sh`](../nds/src/app/main.sh) are short and readable.
2. **Clone without installing** — download only, then inspect:
   ```bash
   curl -sSL https://raw.githubusercontent.com/CodeAnthem/thundercast/main/nds/start.sh | bash -s -- --no-exec
   ls /tmp/thundercast
   ```
3. **Manual steps** — clone with `git clone --recurse-submodules` and run `sudo bash nds/src/app/main.sh` yourself when you are satisfied. A GitHub source archive or `git archive` omits submodule files, so it has no `utilities/essentials/src/essentials.sh` and is not an install source.
4. **CI** — the product workflows under `.github/workflows/` are disabled with `if: false`. They are not required checks. Run the product self-tests locally before opening a PR. Operator backlog: [nds/docs/TODO.md](../nds/docs/TODO.md).

## Forks and renamed repositories

`nds/start.sh` does not read `NDS_REPO_URL`, `NDS_REPO_NAME`, the caller environment, or `remote.origin.url`. The repository URL, the runtime URL, and `/tmp/thundercast` are fixed in the script. A fork has to change those assignments. There is no environment override.

## Supply-chain hygiene

- Prefer cloning over piping when you are unsure.
- Use `--no-exec` to fetch the tree without starting the installer.
- If `nds/start.sh` reports untracked files in `/tmp/thundercast`, treat that as suspicious — the script can offer to delete them before continuing.
