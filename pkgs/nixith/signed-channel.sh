# Sourced by nixith. A channel transports Nixpkgs pins in a linear history of
# SSH-signed commits. The remote cannot replace the local trust configuration.
channel_name() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ && $1 != stable && $1 != unstable ]]; }
channel_registry() {
    local directory
    directory=$(realpath -m -- "$(dirname "$(config_file)")") || return
    printf '%s/.nixith/channels\n' "$directory"
}
channel_git() (
    unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY \
        GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CONFIG GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_TEMPLATE_DIR
    export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_TERMINAL_PROMPT=0
    git -c core.hooksPath=/dev/null -c protocol.ext.allow=never "$@"
)

valid_channel_pin() {
    jq -ceS '
      select(type == "object")
      | select(.rev | type == "string" and test("^[0-9a-f]{40}$"))
      | select(.sha256 | type == "string" and test("^sha256-[A-Za-z0-9+/]{43}=$"))
      | select(all(keys[]; . == "branch" or . == "release" or . == "rev" or . == "sha256"))
      | select((.branch // "" | type == "string") and (.release // "" | type == "string"))
    '
}

channel_manifest() {
    local repository=$1 commit=$2
    channel_git -C "$repository" show "$commit:nixpkgs.json" | valid_channel_pin ||
        die "commit $commit does not contain a valid nixpkgs.json pin"
}

verify_channel_commit() {
    local repository=$1 commit=$2
    channel_git -C "$repository" \
        -c gpg.format=ssh -c "gpg.ssh.program=$ssh_keygen" \
        -c "gpg.ssh.allowedSignersFile=$repository/allowed-signers" \
        -c gpg.program=false -c gpg.x509.program=false -c gpg.minTrustLevel=fully \
        verify-commit "$commit" >/dev/null 2>&1 || die "untrusted signature on channel commit $commit"
    channel_manifest "$repository" "$commit" >/dev/null
}

verify_channel_range() {
    local repository=$1 from=$2 to=$3 commits commit merges
    channel_git -C "$repository" merge-base --is-ancestor "$from" "$to" ||
        die "channel history rewinds or does not descend from $from"
    merges=$(channel_git -C "$repository" rev-list --merges "$from..$to") || die "cannot read channel history"
    [[ -z $merges ]] ||
        die "signed channel history must be linear"
    commits=$(channel_git -C "$repository" rev-list --reverse "$from..$to") || die "cannot read channel history"
    for commit in $commits; do verify_channel_commit "$repository" "$commit"; done
}

fetch_signed_channel() {
    local repository=$1 url tip anchor base
    url=$(cat "$repository/url")
    anchor=$(cat "$repository/anchor")
    channel_git -C "$repository" fetch --quiet --no-tags -- "$url" HEAD || die "unable to fetch $url"
    tip=$(channel_git -C "$repository" rev-parse --verify 'FETCH_HEAD^{commit}') || die "channel HEAD is unavailable"
    if ! base=$(channel_git -C "$repository" rev-parse --verify refs/nixith/accepted 2>/dev/null); then
        base=$anchor
        verify_channel_commit "$repository" "$anchor"
    fi
    verify_channel_range "$repository" "$base" "$tip"
    channel_git -C "$repository" update-ref refs/nixith/accepted "$tip" || die "cannot record the verified channel tip"
    printf '%s\n' "$tip"
}

channel_export() {
    local name=$1 requested=${2:-} repository anchor tip
    channel_name "$name" || die "invalid signed channel name: $name"
    repository=$(channel_registry)/$name
    [[ -d $repository ]] || die "unknown signed channel: $name"
    tip=$(channel_git -C "$repository" rev-parse --verify refs/nixith/accepted) || die "update $name first"
    if [[ -n $requested ]]; then
        [[ $requested =~ ^[0-9a-f]{40}$ ]] || die "select a channel commit by its full hash"
        anchor=$(cat "$repository/anchor")
        channel_git -C "$repository" merge-base --is-ancestor "$anchor" "$requested" &&
            channel_git -C "$repository" merge-base --is-ancestor "$requested" "$tip" ||
            die "commit $requested is outside the verified history of $name"
    fi
    channel_manifest "$repository" "${requested:-$tip}"
}

signed_channel() (
    local operation=$1 name=${2:-} registry repository anchor tip tmp=''
    registry=$(channel_registry)
    case $operation in
        list)
            if [[ -d $registry ]]; then
                local repo
                for repo in "$registry"/*; do
                    [[ -d $repo ]] && printf '%s\n' "${repo##*/}"
                done
            fi
            return 0 ;;
        export)
            (( $# == 2 || $# == 3 )) || die "usage: nixith channel export NAME [COMMIT]"
            channel_export "$name" "${3:-}"
            return ;;
    esac
    channel_name "$name" || die "invalid signed channel name: $name"
    repository=$registry/$name
    case $operation in
        trust|update|use)
            [[ -d $registry ]] || install -d -m 0755 -- "$registry"
            exec 9>"$registry/.lock"
            flock -x 9 ;;
    esac
    trap 'if [[ -n $tmp ]]; then rm -rf -- "$tmp"; fi' EXIT
    case $operation in
        trust)
            (( $# == 5 )) || die "usage: nixith channel trust NAME URL INTRO_COMMIT ALLOWED_SIGNERS"
            [[ ! -e $repository ]] || die "signed channel $name already exists"
            case $3 in https://*|ssh://*|file://*) ;; *) die "channel URL must use HTTPS, SSH or file://" ;; esac
            [[ $4 =~ ^[0-9a-f]{40}$ ]] || die "introduce the channel with a full commit hash"
            [[ -s $5 ]] || die "the OpenSSH allowed-signers file is empty or missing"
            tmp=$(mktemp -d "$registry/.trust.XXXXXXXX")
            channel_git init --bare --quiet "$tmp"
            printf '%s\n' "$3" > "$tmp/url"
            printf '%s\n' "$4" > "$tmp/anchor"
            install -m 0644 -- "$5" "$tmp/allowed-signers"
            tip=$(fetch_signed_channel "$tmp") || return
            chmod 0755 "$tmp"
            mv -T -- "$tmp" "$repository"
            tmp=''
            printf '%s %s\n' "$name" "$tip" ;;
        update)
            (( $# == 2 )) || die "usage: nixith channel update NAME"
            [[ -d $repository ]] || die "unknown signed channel: $name"
            tip=$(fetch_signed_channel "$repository") || return
            printf '%s %s\n' "$name" "$tip" ;;
        verify|log)
            (( $# == 2 )) || die "usage: nixith channel $operation NAME"
            [[ -d $repository ]] || die "unknown signed channel: $name"
            tip=$(channel_git -C "$repository" rev-parse --verify refs/nixith/accepted) || return
            anchor=$(cat "$repository/anchor")
            if [[ $operation == verify ]]; then
                verify_channel_commit "$repository" "$anchor"
                verify_channel_range "$repository" "$anchor" "$tip"
                printf '%s verified through %s\n' "$name" "$tip"
            else
                channel_git -C "$repository" log --format='%H %s' --first-parent "$anchor..$tip"
                channel_git -C "$repository" show -s --format='%H %s' "$anchor"
            fi ;;
        use)
            (( $# == 2 || $# == 3 )) || die "usage: nixith channel use NAME [COMMIT]"
            local dest
            dest=$(dirname "$(config_file)")/nixpkgs.json
            tmp=$(mktemp "${dest}.XXXXXXXX")
            channel_export "$name" "${3:-}" > "$tmp"
            chmod 0644 "$tmp"
            mv -fT -- "$tmp" "$dest"
            tmp=''
            printf 'Saved %s\n' "$dest" ;;
        *) die "unknown signed channel action: $operation" ;;
    esac
)
