# Which files an installation owns. scripts/install.sh and
# scripts/install-lint.sh source this. Each keeps a list of what it
# installed, a line for each directory (`d ./path`) and file (`f ./path`),
# and replaces a tree only if the tree holds nothing else.

# Lists the tree $1. A link or a special file is an `o` line, which no
# list has. Finder writes .DS_Store files by itself, so they are left out.
# Fails for a name with a newline, which would read as two lines. Callers
# run these functions where `set -e` does not apply, so each step is checked.
list_tree() {
    listed_odd=$(cd "$1" && find . -name '*
*') || return 1
    if [ -n "$listed_odd" ]; then
        echo "a file name has a newline in it: $1/$listed_odd" >&2
        return 1
    fi
    listed_dirs=$(cd "$1" && find . -mindepth 1 -type d) || return 1
    listed_files=$(cd "$1" && find . -mindepth 1 -type f ! -name .DS_Store) || return 1
    listed_others=$(cd "$1" && find . -mindepth 1 ! -type d ! -type f) || return 1
    mark d "$listed_dirs" && mark f "$listed_files" && mark o "$listed_others"
}

# Prints the paths $2 as lines of the kind $1.
mark() {
    [ -z "$2" ] || printf '%s\n' "$2" | sed "s/^/$1 /"
}

# Puts the paths of a list on stdin below $1.
below() {
    sed "s|^\(.\) \./|\1 ./$1/|"
}

# Lists the tree $1 as it is installed, below $2.
list_below() {
    listed=$(list_tree "$1") || return 1
    [ -z "$listed" ] || printf '%s\n' "$listed" | below "$2"
}

# What install-lint.sh installs from the checkout $1.
lint_files() {
    printf '%s\n' 'f ./parser.so' 'f ./VERSION' 'f ./files' 'd ./rules' 'd ./rule-tests' &&
        list_below "$1/lint/rules" rules &&
        list_below "$1/lint/rule-tests" rule-tests
}

# Prints the lines of the list $2 that are not in the list $1.
not_listed() {
    printf '%s\n\n%s\n' "$1" "$2" |
        awk '!second && /^$/ { second = 1; next } !second { known[$0] = 1; next } $0 != "" && !($0 in known)'
}

# Removes the files of the list $2 from the tree $1, then its directories.
# Fails, leaving the rest, if the tree holds anything else: a program that
# had it open may have added a file since it was listed.
remove_listed() {
    if [ -L "$1" ]; then
        rm "$1"
        return
    fi
    printf '%s\n' "$2" | sed -n 's/^f //p' | (
        cd "$1" || exit 1
        while IFS= read -r listed_file; do rm -f "$listed_file"; done
    )
    find "$1" -type f -name .DS_Store -exec rm -f {} +
    find "$1" -depth -type d -exec rmdir {} + 2> /dev/null
    [ ! -e "$1" ]
}
