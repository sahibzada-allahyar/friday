# Shared by build.sh and release.sh. Resolve the existing parent before creating
# anything. In particular, a symlink followed by .. uses its physical parent.
output_directory() (
    local parent=$1 suffix= leaf
    while [[ ! -d "$parent" ]]; do
        leaf=${parent##*/}
        [[ "$leaf" != .. ]] || fail "Resolve missing parents before using '..' in an output path."
        [[ -z "$leaf" || "$leaf" == . ]] || suffix="/$leaf$suffix"
        case $parent in
            */*) parent=${parent%/*}; parent=${parent:-/} ;;
            *) parent=. ;;
        esac
    done
    cd -P -- "$parent" || fail "Cannot resolve the output directory."
    [[ "$PWD$suffix" != *[[:cntrl:]]* ]] || fail "Invalid output path."
    [[ "$PWD$suffix/" != *.[aA][pP][pP]/* ]] || fail "Choose a destination outside an app."
    printf '%s\n' "$PWD$suffix"
)
