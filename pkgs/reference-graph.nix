# Same shape as the references.nix produced by nixpkgs' replaceDependencies.
# Both the rewriter and the symbol checker consume this exact derivation.
# Keep the graph in one process: a desktop closure has many thousands of edges.
{ runCommandLocal }:
root:
runCommandLocal "references.nix" {
  exportReferencesGraph = [ "graph" root ];
} ''
  LC_ALL=C awk '
    BEGIN { print "{" }
    {
      path = $0
      printf "  \"%s\" = [\n", path
      if (getline <= 0 || getline <= 0 || $0 !~ /^[0-9]+$/) exit 1
      count = $0
      for (i = 0; i < count; i++) {
        if (getline <= 0) exit 1
        if ($0 != path) printf "    \"%s\"\n", $0
      }
      print "  ];"
    }
    END { if (!NR) exit 1; print "}" }
  ' graph > "$out"
''
