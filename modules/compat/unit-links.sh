# Sourced only by generateUnits. Avoid a fork per new unit, alias and
# .wants link. A builder without Bash loadables uses the original tools.
enable -f "${BASH%/bin/bash}/lib/bash/basename" basename 2>/dev/null || :
unitLn=$(type -P ln)
if enable -f "${BASH%/bin/bash}/lib/bash/ln" ln 2>/dev/null; then
  ln() {
    # Bash's ln has different overwrite semantics and can reject -n.
    # Only use it to create a fresh symlink with an explicit destination.
    if [[ $# == 3 && ($1 == -s || $1 == -fs || $1 == -sfn) &&
          $2 != -* && $2 != */ && $3 == "$out/"* ]]; then
      local dest=$3
      if [[ $dest == */ && -d $dest ]]; then dest+=${2##*/}; fi
      if [[ $dest != */ && ! -e $dest && ! -L $dest ]]; then
        builtin ln -s "$2" "$dest"
        return
      fi
    fi
    "$unitLn" "$@"
  }
fi

# Many units populate the same target directory.
mkdir() {
  if [[ $# == 2 && $1 == -p && -d $2 ]]; then return 0; fi
  command mkdir "$@"
}
