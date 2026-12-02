#!/usr/bin/env bash
# ==================================================================================================
# NDS - start.sh bootstrap, without installing a system
# ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::
# Date:          Created: 2026-12-02 | Modified: 2026-12-02
# Description:   Local repositories only. No disk partitioning and no live ISO.
# ==================================================================================================

_start_fail() {
    _start_bad=1
    bts_fail "$1"
}

_start_ok() {
    [[ ${_start_bad:-0} -eq 0 ]] && bts_pass "$1"
}

_start_cleanup() {
    [[ -n ${_start_fix:-} && -d ${_start_fix} ]] && rm -rf -- "$_start_fix"
    unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0
    unset _start_fix _start_script _start_dir _start_foundry_sha _start_url
    return 0
}

_start_git() {
    git -C "$1" -c user.email=start-test@example.com -c user.name="Start Test" "${@:2}" >/dev/null
}

_start_commit() {
    git -C "$1" add -A
    _start_git "$1" commit -q -m "$2"
}

_start_entry() {
    mkdir -p -- "$1/nds/src/app"
    cat >"$1/nds/src/app/main.sh" <<'EOF'
#!/bin/bash
[[ -n ${NDS_START_MARKER:-} ]] || exit 1
printf '%s\n' "$*" >"$NDS_START_MARKER"
EOF
    chmod +x "$1/nds/src/app/main.sh"
}

# Build a parent with a legacy branch and a main branch that pins local submodules.
_start_fixture() {
    local url probe_url
    _start_cleanup
    _start_fix=$(mktemp -d)
    export GIT_CONFIG_COUNT=1
    export GIT_CONFIG_KEY_0=protocol.file.allow
    export GIT_CONFIG_VALUE_0=always

    git init -q -b main "$_start_fix/foundry"
    mkdir -p -- "$_start_fix/foundry/src"
    printf '#!/bin/bash\nprintf foundry\\n\n' >"$_start_fix/foundry/src/essentials.sh"
    chmod +x "$_start_fix/foundry/src/essentials.sh"
    _start_commit "$_start_fix/foundry" "foundry"
    _start_foundry_sha=$(git -C "$_start_fix/foundry" rev-parse HEAD)

    git init -q -b main "$_start_fix/probe"
    printf '#!/bin/bash\nprintf probe\\n\n' >"$_start_fix/probe/main.sh"
    _start_commit "$_start_fix/probe" "probe"

    url="file://${_start_fix}/foundry"
    probe_url="file://${_start_fix}/probe"
    git init -q -b main "$_start_fix/src"
    _start_entry "$_start_fix/src"
    mkdir -p -- "$_start_fix/src/utilities/essentials" "$_start_fix/src/utilities/bashTestSuite"
    printf '#!/bin/bash\nprintf legacy\\n\n' >"$_start_fix/src/utilities/essentials/essentials.sh"
    printf '#!/bin/bash\nprintf legacy-probe\\n\n' >"$_start_fix/src/utilities/bashTestSuite/main.sh"
    _start_commit "$_start_fix/src" "legacy"
    _start_git "$_start_fix/src" branch legacy

    git -C "$_start_fix/src" rm -qr utilities/essentials utilities/bashTestSuite
    git -C "$_start_fix/src" submodule add -- "$url" utilities/essentials >/dev/null 2>&1
    git -C "$_start_fix/src" submodule add -- "$probe_url" utilities/bashTestSuite >/dev/null 2>&1
    git -C "$_start_fix/src" config -f .gitmodules submodule.utilities/essentials.url "$url"
    git -C "$_start_fix/src" config -f .gitmodules submodule.utilities/bashTestSuite.url "$probe_url"
    _start_commit "$_start_fix/src" "pins"
    git clone -q --bare "$_start_fix/src" "$_start_fix/origin.git"

    _start_dir="$_start_fix/checkout"
    _start_url="$url"
    sed \
        -e "s#^REPO_URL=.*#REPO_URL=file://${_start_fix}/origin.git#" \
        -e "s#^REPO_DIR=.*#REPO_DIR=${_start_dir}#" \
        -e "s#^RUNTIME_URL=.*#RUNTIME_URL=${url}#" \
        -e 's#git -c core.hooksPath=/dev/null -c submodule.recurse=false#git -c core.hooksPath=/dev/null -c submodule.recurse=false -c protocol.file.allow=always#' \
        "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/nds/start.sh" >"$_start_fix/start.sh"
}

_start_run() {
    local err rc
    err="$_start_fix/err"
    : >"$err"
    set +e
    env GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always \
        NDS_START_MARKER="$_start_fix/marker" \
        bash "$_start_fix/start.sh" "$@" >"$_start_fix/out" 2>"$err"
    rc=$?
    set +e
    _start_rc=$rc
    _start_err=$(cat "$err")
}

_start_branch() {
    local name="$1" dir
    dir="$_start_fix/src"
    _start_git "$dir" switch -q -c "$name"
    _start_commit "$dir" "$name"
    git -C "$dir" push -q "$_start_fix/origin.git" "$name"
}

suite_start_fresh_and_update() {
    _start_bad=0
    _start_fixture
    _start_run --no-exec
    [[ $_start_rc -eq 0 ]] || _start_fail "fresh clone exited ${_start_rc}: ${_start_err}"
    [[ ! -e $_start_fix/marker ]] || _start_fail "no-exec ran the entry"
    local got
    got=$(git -C "$_start_dir/utilities/essentials" rev-parse HEAD)
    [[ $got == "$_start_foundry_sha" ]] || _start_fail "pin is ${got}"
    [[ -f $_start_dir/utilities/essentials/src/essentials.sh && ! -L $_start_dir/utilities/essentials/src/essentials.sh ]] \
        || _start_fail "entry is not a regular file"
    [[ ! -e $_start_dir/utilities/bashTestSuite/.git ]] || _start_fail "BashProbe was initialized"
    _start_run --no-exec
    [[ $_start_rc -eq 0 ]] || _start_fail "update exited ${_start_rc}: ${_start_err}"
    [[ $_start_rc -eq 0 ]] && _start_ok "fresh clone and update keep the pin and skip BashProbe"
    _start_cleanup
}

suite_start_legacy_transition() {
    _start_bad=0
    _start_fixture
    rm -rf -- "$_start_dir"
    _start_run --branch:legacy --no-exec
    [[ $_start_rc -eq 0 ]] || _start_fail "legacy clone exited ${_start_rc}: ${_start_err}"
    [[ $(< "$_start_dir/utilities/essentials/essentials.sh") == *"legacy"* ]] || _start_fail "legacy entry was replaced"
    [[ ! -e $_start_dir/utilities/bashTestSuite/.git ]] || _start_fail "legacy clone initialized BashProbe"
    _start_run --branch:main --no-exec
    [[ $_start_rc -eq 0 ]] || _start_fail "legacy to pin exited ${_start_rc}: ${_start_err}"
    [[ $(git -C "$_start_dir/utilities/essentials" rev-parse HEAD) == "$_start_foundry_sha" ]] \
        || _start_fail "legacy to pin did not reach the gitlink"
    _start_run --branch:legacy --no-exec
    [[ $_start_rc -eq 0 ]] || _start_fail "pin to legacy exited ${_start_rc}: ${_start_err}"
    [[ ! -e $_start_dir/utilities/essentials/.git ]] || _start_fail "legacy checkout is still a submodule"
    [[ $(< "$_start_dir/utilities/essentials/essentials.sh") == *"legacy"* ]] || _start_fail "reverse transition lost the legacy entry"
    _start_ok "legacy and gitlink transitions"
    _start_cleanup
}

suite_start_refuses_dirty() {
    _start_bad=0
    _start_fixture
    _start_run --no-exec
    printf 'dirt\n' >>"$_start_dir/utilities/essentials/src/essentials.sh"
    _start_run --no-exec
    [[ $_start_rc -eq 1 ]] || _start_fail "dirty submodule exited ${_start_rc}"
    [[ $_start_err == *"will not delete"* ]] || _start_fail "dirty submodule gave no keep instruction"
    [[ $(< "$_start_dir/utilities/essentials/src/essentials.sh") == *dirt* ]] || _start_fail "dirty edit was removed"
    git -C "$_start_dir/utilities/essentials" checkout -q -- src/essentials.sh
    printf 'x\n' >"$_start_dir/utilities/essentials/untracked.txt"
    _start_run --no-exec
    [[ $_start_rc -eq 1 ]] || _start_fail "untracked runtime file exited ${_start_rc}"
    [[ -f $_start_dir/utilities/essentials/untracked.txt ]] || _start_fail "untracked runtime file was removed"
    _start_ok "dirty and untracked runtime checkouts are refused"
    _start_cleanup
}

suite_start_refuses_dirty_legacy() {
    _start_bad=0
    _start_fixture
    rm -rf -- "$_start_dir"
    _start_run --branch:legacy --no-exec
    printf 'dirt\n' >>"$_start_dir/utilities/essentials/essentials.sh"
    _start_run --branch:main --no-exec
    [[ $_start_rc -eq 1 ]] || _start_fail "dirty legacy exited ${_start_rc}"
    [[ $(< "$_start_dir/utilities/essentials/essentials.sh") == *dirt* ]] || _start_fail "dirty legacy file was replaced"
    _start_ok "dirty legacy runtime blocks the gitlink transition"
    _start_cleanup
}

suite_start_failure_cases() {
    _start_bad=0
    _start_fixture
    local bad="file://${_start_fix}/missing-foundry"
    _start_git "$_start_fix/src" switch -q -c broken
    git -C "$_start_fix/src" config -f .gitmodules submodule.utilities/essentials.url "$bad"
    _start_commit "$_start_fix/src" "broken"
    git -C "$_start_fix/src" push -q "$_start_fix/origin.git" broken
    sed -i "s#^RUNTIME_URL=.*#RUNTIME_URL=${bad}#" "$_start_fix/start.sh"
    rm -rf -- "$_start_dir"
    _start_run --branch:broken --no-exec
    [[ $_start_rc -eq 1 ]] || _start_fail "unreachable runtime exited ${_start_rc}"
    [[ $_start_err == *"NDS was not started"* ]] || _start_fail "unreachable runtime did not say NDS stayed stopped"
    [[ ! -e $_start_fix/marker ]] || _start_fail "unreachable runtime started NDS"

    _start_git "$_start_fix/src" switch -q main
    local fake=0123456789abcdef0123456789abcdef01234567
    _start_git "$_start_fix/src" switch -q -c badpin
    git -C "$_start_fix/src" update-index --cacheinfo "160000,${fake},utilities/essentials"
    _start_git "$_start_fix/src" commit -q -m "badpin"
    git -C "$_start_fix/src" push -q "$_start_fix/origin.git" badpin
    sed -i "s#^RUNTIME_URL=.*#RUNTIME_URL=${_start_url}#" "$_start_fix/start.sh"
    rm -rf -- "$_start_dir"
    _start_run --branch:badpin --no-exec
    [[ $_start_rc -eq 1 ]] || _start_fail "wrong pin exited ${_start_rc}"
    [[ ! -e $_start_fix/marker ]] || _start_fail "wrong pin started NDS"

    _start_git "$_start_fix/src" switch -q main
    _start_git "$_start_fix/src" switch -q -c stripped
    git -C "$_start_fix/src" rm -qrf utilities/essentials utilities/bashTestSuite .gitmodules >/dev/null
    _start_commit "$_start_fix/src" "stripped"
    git -C "$_start_fix/src" push -q "$_start_fix/origin.git" stripped
    rm -rf -- "$_start_dir"
    _start_run --branch:stripped --no-exec
    [[ $_start_rc -eq 1 ]] || _start_fail "missing library exited ${_start_rc}"
    [[ $_start_err == *"no runtime library"* ]] || _start_fail "missing library was not named"

    rm -rf -- "$_start_dir"
    sed -i "s#^RUNTIME_URL=.*#RUNTIME_URL=${_start_url}#" "$_start_fix/start.sh"
    _start_run --branch:main --no-exec
    [[ $_start_rc -eq 0 ]] || _start_fail "retry after a failed fetch exited ${_start_rc}: ${_start_err}"
    _start_ok "unreachable, wrong pin, missing library, and retry"
    _start_cleanup
}

suite_start_symlink_and_arguments() {
    _start_bad=0
    _start_fixture
    _start_run --no-exec
    rm -rf -- "$_start_dir/utilities/essentials"
    ln -s /tmp "$_start_dir/utilities/essentials"
    _start_run --no-exec
    [[ $_start_rc -eq 1 ]] || _start_fail "symlink exited ${_start_rc}"
    [[ $_start_err == *"symlink"* ]] || _start_fail "symlink was not refused"
    [[ -L $_start_dir/utilities/essentials ]] || _start_fail "symlink was replaced"

    rm -rf -- "$_start_dir"
    _start_run -- --hello
    [[ $_start_rc -eq 0 ]] || _start_fail "exec exited ${_start_rc}: ${_start_err}"
    [[ $(< "$_start_fix/marker") == "--hello" ]] || _start_fail "arguments were not forwarded"
    rm -f -- "$_start_fix/marker"
    _start_run -- --no-exec
    [[ $(< "$_start_fix/marker") == "--no-exec" ]] || _start_fail "arguments after -- were parsed as flags"
    _start_ok "symlink is refused and arguments are forwarded"
    _start_cleanup
}

suite_start_parent_untracked_and_reset() {
    _start_bad=0
    _start_fixture
    _start_run --no-exec
    printf 'stray\n' >"$_start_dir/stray.txt"
    _start_run --no-exec
    [[ $_start_rc -eq 0 ]] || _start_fail "parent untracked file exited ${_start_rc}"
    [[ -f $_start_dir/stray.txt ]] || _start_fail "parent untracked file was deleted"
    [[ $_start_err == *"Untracked"* ]] || _start_fail "parent untracked file was not reported"

    printf '#!/bin/bash\nprintf other\\n\n' >"$_start_fix/foundry/src/essentials.sh"
    _start_commit "$_start_fix/foundry" "other"
    local other
    other=$(git -C "$_start_fix/foundry" rev-parse HEAD)
    git -C "$_start_dir/utilities/essentials" fetch -q origin
    git -C "$_start_dir/utilities/essentials" checkout -q "$other"
    _start_run --no-exec
    [[ $_start_rc -eq 0 ]] || _start_fail "clean wrong sha exited ${_start_rc}: ${_start_err}"
    [[ $(git -C "$_start_dir/utilities/essentials" rev-parse HEAD) == "$_start_foundry_sha" ]] \
        || _start_fail "clean wrong sha was not restored to the pin"
    _start_ok "parent untracked files stay, and a clean wrong pin is restored"
    _start_cleanup
}

suite_start_rejects_credential_url() {
    _start_bad=0
    _start_fixture
    local dirty="https://user:secret@github.com/CodeAnthem/bash-foundry.git"
    _start_git "$_start_fix/src" switch -q -c creds
    git -C "$_start_fix/src" config -f .gitmodules submodule.utilities/essentials.url "$dirty"
    _start_commit "$_start_fix/src" "creds"
    git -C "$_start_fix/src" push -q "$_start_fix/origin.git" creds
    sed -i "s#^RUNTIME_URL=.*#RUNTIME_URL=${dirty}#" "$_start_fix/start.sh"
    rm -rf -- "$_start_dir"
    _start_run --branch:creds --no-exec
    [[ $_start_rc -eq 1 ]] || _start_fail "credential URL exited ${_start_rc}"
    [[ $_start_err == *"must not contain credentials"* ]] || _start_fail "credential URL was accepted"
    [[ ! -e $_start_fix/marker ]] || _start_fail "credential URL started NDS"
    _start_ok "a credentialed runtime URL is refused"
    _start_cleanup
}

suite_start_ignores_config_redirect() {
    _start_bad=0
    _start_fixture
    mkdir -p -- "$_start_fix/home"
    cat >"$_start_fix/home/.gitconfig" <<EOF
[url "file://${_start_fix}/missing-foundry"]
	insteadOf = ${_start_url}
EOF
    set +e
    env HOME="$_start_fix/home" \
        GIT_CONFIG_COUNT=1 \
        GIT_CONFIG_KEY_0="url.file://${_start_fix}/missing-foundry.insteadOf" \
        GIT_CONFIG_VALUE_0="$_start_url" \
        bash "$_start_fix/start.sh" --no-exec >"$_start_fix/out" 2>"$_start_fix/err"
    _start_rc=$?
    set +e
    _start_err=$(cat "$_start_fix/err")
    [[ $_start_rc -eq 0 ]] || _start_fail "config redirect exited ${_start_rc}: ${_start_err}"
    [[ $(git -C "$_start_dir/utilities/essentials" rev-parse HEAD) == "$_start_foundry_sha" ]] \
        || _start_fail "config redirect changed the pin"
    _start_ok "user and environment git config cannot redirect the runtime"
    _start_cleanup
}

suite_start_refuses_local_url_rewrite() {
    _start_bad=0
    _start_fixture
    _start_run --no-exec
    git -C "$_start_dir" config --local "url.file://${_start_fix}/missing-foundry.insteadOf" "$_start_url"
    _start_run --no-exec
    [[ $_start_rc -eq 1 ]] || _start_fail "local insteadOf exited ${_start_rc}: ${_start_err}"
    [[ $_start_err == *"rewrites repository URLs"* ]] || _start_fail "local insteadOf was not refused"
    [[ $(git -C "$_start_dir/utilities/essentials" rev-parse HEAD) == "$_start_foundry_sha" ]] \
        || _start_fail "local insteadOf refusal changed the pin"
    _start_ok "a pre-seeded URL rewrite is refused and the pin stays"
    _start_cleanup
}
