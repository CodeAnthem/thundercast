#!/usr/bin/env bash
# ==================================================================================================
# Get a git repository onto disk
# ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::
# Date:          Created: 2025-10-12 | Modified: 2026-12-02
# Description:   Clone or update a repository, then optionally execute a script inside it.
# ==================================================================================================

set -euo pipefail

# ----------------------------------------------------------------------------------
# CONFIG
# ----------------------------------------------------------------------------------
REPO_URL=https://github.com/CodeAnthem/thundercast.git
REPO_DIR=/tmp/thundercast
ENTRY=nds/src/app/main.sh
# Live installs need BashFoundry only. BashProbe is not initialized.
# A gitlink checkout uses the current entry. A tracked legacy tree still has the old file.
RUNTIME_PATH=utilities/essentials
RUNTIME_ENTRY=utilities/essentials/src/essentials.sh
RUNTIME_LEGACY_ENTRY=utilities/essentials/essentials.sh
RUNTIME_URL=https://github.com/CodeAnthem/bash-foundry.git

readonly REPO_URL REPO_DIR ENTRY RUNTIME_PATH RUNTIME_ENTRY RUNTIME_LEGACY_ENTRY RUNTIME_URL
readonly -a DEFAULT_BRANCHES=(main master)

# ----------------------------------------------------------------------------------
# RUNTIME
# ----------------------------------------------------------------------------------
NO_EXEC=0
TARGET_BRANCH=""
TARGET_SCRIPT_ARGS=()
REMOTE_HEADS=""

# ----------------------------------------------------------------------------------
# HELPERS
# ----------------------------------------------------------------------------------
log() { printf '  [%s] - %s\n' "$1" "$2" >&2; }

die() {
    log FAIL "$1"
    shift
    [[ $# -eq 0 ]] || printf '  -> %s\n' "$@" >&2
    exit 1
}

# Caller GIT_* vars and the user config must not rewrite the hardcoded URLs.
# Repo hooks must not run on a pre-seeded tree.
git() {
    env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE \
        -u GIT_CONFIG_COUNT -u GIT_CONFIG_PARAMETERS \
        GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null \
        git -c core.hooksPath=/dev/null -c submodule.recurse=false "$@"
}

# A pre-seeded config can redirect a URL that the script otherwise hardcodes.
refuse_url_rewrite() {
    local repo="$1"
    if ! git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        return 0
    fi
    if git -C "$repo" config --local --get-regexp \
        '^(url\..*\.insteadof|url\..*\.pushinsteadof|include\.path|includeif\..*\.path)$' \
        >/dev/null 2>&1; then
        die "Git config rewrites repository URLs" \
            "Path: ${repo}" \
            "Remove that rewrite and run this again" \
            "This command will not follow it"
    fi
}

# ----------------------------------------------------------------------------------
# ARGUMENT PARSING
# ----------------------------------------------------------------------------------
parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case $1 in
            --branch:*)
                TARGET_BRANCH=${1#--branch:}
                [[ -n $TARGET_BRANCH && $TARGET_BRANCH != -* ]] || die "Invalid branch name"
                ;;
            -n|--no-exec) NO_EXEC=1 ;;
            --)
                shift
                TARGET_SCRIPT_ARGS+=("$@")
                return 0
                ;;
            *) TARGET_SCRIPT_ARGS+=("$1") ;;
        esac
        shift
    done
}

# ----------------------------------------------------------------------------------
# BRANCH VALIDATION
# ----------------------------------------------------------------------------------
load_remote_heads() {
    REMOTE_HEADS=${ git ls-remote --heads -- "$REPO_URL"; } || die \
        "Repository is unreachable" \
        "Repository: ${REPO_URL}"
}

has_remote_branch() {
    [[ $'\n'"$REMOTE_HEADS"$'\n' == *$'\trefs/heads/'"$1"$'\n'* ]]
}

select_branch() {
    local branch

    if [[ -n $TARGET_BRANCH ]]; then
        has_remote_branch "$TARGET_BRANCH" || die \
            "Branch '${TARGET_BRANCH}' does not exist in repository" \
            "Repository: ${REPO_URL}" \
            "Please specify a valid branch using --branch:name"
        log INFO "Using branch: ${TARGET_BRANCH}"
        return 0
    fi

    for branch in "${DEFAULT_BRANCHES[@]}"; do
        if has_remote_branch "$branch"; then
            TARGET_BRANCH=$branch
            log INFO "Using default branch: ${TARGET_BRANCH}"
            return 0
        fi
    done

    log WARN "None of the default branches exist"
    printf '  -> %s\n' "Tried: ${DEFAULT_BRANCHES[*]}" "Repository: ${REPO_URL}" >&2
    exit 1
}

# ----------------------------------------------------------------------------------
# RUNTIME LIBRARY
# ----------------------------------------------------------------------------------
runtime_dir() { printf '%s/%s\n' "$REPO_DIR" "$RUNTIME_PATH"; }

# gitlink, tree, or missing. The path itself, not its children.
runtime_tree_kind() {
    local rev="$1" line mode
    line=$(git -C "$REPO_DIR" ls-tree "$rev" -- "$RUNTIME_PATH") || die \
        "Failed to inspect ${RUNTIME_PATH}"
    [[ -n $line ]] || { printf 'missing\n'; return 0; }
    mode=${line%% *}
    if [[ $mode == 160000 ]]; then
        printf 'gitlink\n'
    else
        printf 'tree\n'
    fi
}

# symlink, absent, submodule, directory, or other.
runtime_worktree_kind() {
    local dir
    dir=$(runtime_dir)
    if [[ -L $dir ]]; then
        printf 'symlink\n'
    elif [[ ! -e $dir ]]; then
        printf 'absent\n'
    elif [[ -e ${dir}/.git ]]; then
        printf 'submodule\n'
    elif [[ -d $dir ]]; then
        printf 'directory\n'
    else
        printf 'other\n'
    fi
}

runtime_require_entry() {
    local dir entry real root entry_rel="${1:-$RUNTIME_ENTRY}"
    dir=$(runtime_dir)
    entry=${REPO_DIR}/${entry_rel}
    [[ -f $entry && ! -L $entry ]] || die "Runtime entry is missing" "Path: ${entry}"
    real=$(realpath -- "$entry") || die "Runtime entry is not a real file" "Path: ${entry}"
    root=$(realpath -- "$dir") || die "Runtime path is not a real directory" "Path: ${dir}"
    [[ $real == "${root}/"* ]] || die \
        "Runtime entry is outside the runtime checkout" \
        "Path: ${real}"
}

runtime_refuse_dirty() {
    local where="$1"
    die "Runtime checkout has local changes" \
        "Path: ${where}" \
        "Keep those changes, then run this again" \
        "This command will not delete them"
}

# After fetch, before a forced branch update. A dirty runtime stops the update.
guard_runtime_before_checkout() {
    local target target_kind work dir dirty
    target=$(git -C "$REPO_DIR" rev-parse "origin/${TARGET_BRANCH}") || die \
        "Failed to resolve origin/${TARGET_BRANCH}"
    target_kind=$(runtime_tree_kind "$target")
    work=$(runtime_worktree_kind)
    dir=$(runtime_dir)

    case $work in
        symlink)
            die "Runtime path is a symlink" "Path: ${dir}" "Remove the symlink and run this again"
            ;;
        other)
            die "Runtime path is not a directory" "Path: ${dir}"
            ;;
        directory|submodule)
            [[ -O $dir ]] || die "Runtime path is owned by another user" "Path: ${dir}"
            ;;
    esac

    if [[ $work == directory ]]; then
        dirty=$(git -C "$REPO_DIR" status --porcelain --ignored -- "$RUNTIME_PATH") || die \
            "Failed to inspect ${RUNTIME_PATH}"
        [[ -z $dirty ]] || runtime_refuse_dirty "$dir"
    fi
    if [[ $work == submodule ]]; then
        dirty=$(git -C "$dir" status --porcelain --ignored) || die \
            "Failed to inspect the runtime checkout"
        [[ -z $dirty ]] || runtime_refuse_dirty "$dir"
        if [[ $target_kind == tree ]]; then
            git -C "$REPO_DIR" submodule deinit -- "$RUNTIME_PATH" || die \
                "Could not unregister the clean runtime checkout" \
                "Path: ${dir}"
        fi
    fi
    if [[ $target_kind == missing ]]; then
        die "This commit has no runtime library" \
            "Path: ${RUNTIME_PATH}" \
            "Branch: ${TARGET_BRANCH}"
    fi
}

ensure_runtime() {
    local kind dir recorded sha got dirty
    kind=$(runtime_tree_kind HEAD)
    dir=$(runtime_dir)
    [[ $(runtime_worktree_kind) != symlink ]] || die \
        "Runtime path is a symlink" "Path: ${dir}"

    case $kind in
        missing)
            die "This commit has no runtime library" "Path: ${RUNTIME_PATH}"
            ;;
        tree)
            [[ -d $dir && -O $dir ]] || die \
                "Runtime directory is missing or not owned by you" "Path: ${dir}"
            runtime_require_entry "$RUNTIME_LEGACY_ENTRY"
            ;;
        gitlink)
            recorded=$(git -C "$REPO_DIR" config -f .gitmodules --get "submodule.${RUNTIME_PATH}.url" 2>/dev/null || true)
            [[ -n $recorded ]] || die "Runtime submodule URL is missing" "Path: ${RUNTIME_PATH}"
            [[ $recorded != *"://"*@* && $recorded != git@* ]] || die \
                "Runtime URL must not contain credentials"
            [[ $recorded == "$RUNTIME_URL" ]] || die \
                "Runtime URL is not the approved repository" \
                "Recorded: ${recorded}" \
                "Expected: ${RUNTIME_URL}"
            refuse_url_rewrite "$REPO_DIR"
            [[ ! -e $dir ]] || refuse_url_rewrite "$dir"
            git -C "$REPO_DIR" submodule sync -- "$RUNTIME_PATH" || die "Failed to sync the runtime URL"
            if ! git -C "$REPO_DIR" submodule update --init --checkout -- "$RUNTIME_PATH"; then
                die "Failed to fetch the runtime library" \
                    "URL: ${RUNTIME_URL}" \
                    "Run this command again when the repository is reachable" \
                    "NDS was not started"
            fi
            sha=$(git -C "$REPO_DIR" rev-parse "HEAD:${RUNTIME_PATH}") || die "Failed to read the runtime pin"
            got=$(git -C "$dir" rev-parse HEAD) || die "Runtime checkout has no commit"
            [[ $got == "$sha" ]] || die "Runtime checkout is ${got}, not the pinned ${sha}"
            [[ -O $dir ]] || die "Runtime checkout is owned by another user" "Path: ${dir}"
            runtime_require_entry
            dirty=$(git -C "$dir" status --porcelain --ignored) || die \
                "Failed to inspect the runtime checkout"
            [[ -z $dirty ]] || runtime_refuse_dirty "$dir"
            ;;
        *)
            die "Unexpected runtime tree" "Kind: ${kind}"
            ;;
    esac
    log OK "Runtime library is ready"
}

# ----------------------------------------------------------------------------------
# SETUP REPOSITORY
# ----------------------------------------------------------------------------------
clone_repo() {
    mkdir -m 700 -- "$REPO_DIR" || die "Could not create destination" "Path: ${REPO_DIR}"
    if git clone --quiet --branch "$TARGET_BRANCH" -- "$REPO_URL" "$REPO_DIR"; then
        log OK "Successfully cloned repository"
        return 0
    fi
    rm -rf -- "$REPO_DIR"
    die "Failed to clone repository"
}

update_repo() {
    local origin current
    [[ -d ${REPO_DIR}/.git ]] || die \
        "Destination exists and is not a git repository" \
        "Path: ${REPO_DIR}"

    origin=${ git -C "$REPO_DIR" config --get remote.origin.url 2>/dev/null || true; }
    [[ $origin == "$REPO_URL" ]] || die \
        "Destination is a different repository" \
        "Path: ${REPO_DIR}" \
        "Origin: ${origin:-<none>}" \
        "Expected: ${REPO_URL}"
    refuse_url_rewrite "$REPO_DIR"

    current=${ git -C "$REPO_DIR" rev-parse --abbrev-ref HEAD 2>/dev/null || true; }
    [[ $current == "$TARGET_BRANCH" ]] || log INFO "Switching from ${current:-unknown} to ${TARGET_BRANCH}"

    git -C "$REPO_DIR" fetch --quiet origin "$TARGET_BRANCH" || die "Failed to fetch repository"
    guard_runtime_before_checkout
    git -C "$REPO_DIR" checkout --quiet -f -B "$TARGET_BRANCH" "origin/${TARGET_BRANCH}" || die \
        "Failed to update branch ${TARGET_BRANCH}"
    log OK "Successfully reset repository"
}

place_repo() {
    if [[ -L $REPO_DIR ]]; then
        die "Destination is a symlink" "Path: ${REPO_DIR}"
    fi
    if [[ ! -e $REPO_DIR ]]; then
        clone_repo
        return 0
    fi
    [[ -d $REPO_DIR ]] || die "Destination exists and is not a directory" "Path: ${REPO_DIR}"
    [[ -O $REPO_DIR ]] || die "Destination is owned by another user" "Path: ${REPO_DIR}"
    update_repo
}

# ----------------------------------------------------------------------------------
# SECURITY CHECKS
# ----------------------------------------------------------------------------------
check_untracked_files() {
    local list answer line
    list=${ git -C "$REPO_DIR" clean -ffdx -n; } || die "Failed to list untracked files"
    [[ -n $list ]] || return 0

    log WARN "Untracked or ignored files detected (potential security risk)"
    while IFS= read -r line; do
        printf ' - %s/%s\n' "$REPO_DIR" "${line#Would remove }" >&2
    done <<<"$list"

    # Probe in a subshell: a failed exec would otherwise abort this non-interactive shell.
    if ! (exec 3</dev/tty) 2>/dev/null || ! read -rp " Delete these files to ensure repo purity? [Y/N]: " answer </dev/tty; then
        log WARN "Could not read answer; leaving untracked files in place"
        return 0
    fi
    if [[ ${answer^^} == "Y" ]]; then
        git -C "$REPO_DIR" clean -ffdx --quiet || die "Failed to remove untracked files"
        log OK "Untracked files removed"
        return 0
    fi
    log INFO "Proceeding with untracked files present"
}

# ----------------------------------------------------------------------------------
# MAIN
# ----------------------------------------------------------------------------------
parse_arguments "$@"
load_remote_heads
select_branch
place_repo
ensure_runtime
check_untracked_files

if [[ $NO_EXEC -eq 1 ]]; then
    log INFO "No execution requested, exiting"
    exit 0
fi
if [[ -z $ENTRY ]]; then
    log INFO "No entry script configured, exiting"
    exit 0
fi

entry_path=${REPO_DIR}/${ENTRY}
[[ -f $entry_path ]] || die "Entry script not found" "${entry_path}"

log INFO "Starting ${ENTRY}"
# Failed exec aborts a non-interactive shell. execfail lets noexec /tmp fall through to bash.
shopt -s execfail
[[ -x $entry_path ]] && exec "$entry_path" "${TARGET_SCRIPT_ARGS[@]}" || true
exec bash -euo pipefail -- "$entry_path" "${TARGET_SCRIPT_ARGS[@]}"
