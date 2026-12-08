def edges($data; $names):
  $data | split("\n")[] | select(length > 0) | split("\t") as $row |
  range(0; $names | length) as $index |
  ($row[$index + 1] // "" | split(" ")[] | select(length > 0)) as $target |
  {from: $row[0], to: $target, kind: $names[$index]};

def reachable($root; $edges; $reverse):
  (reduce $edges[] as $edge ({};
    if $reverse then .[$edge.to] += [$edge.from]
    else .[$edge.from] += [$edge.to] end)) as $adjacent |
  {pending: [$root], seen: {}} |
  until(.pending == [];
    .pending[0] as $node | .pending |= .[1:] |
    if .seen[$node] then . else
      .seen[$node] = true | .pending += ($adjacent[$node] // [])
    end) | .seen;

$m[0] as $manifest |
(if $unit == "" then null else
  (if $manifest.units[$unit] or $manifest.aliases[$unit] then $unit else $unit + ".service" end) as $name |
  $manifest.aliases[$name] // $name
end) as $focus |
if $focus != null and ($manifest.units[$focus] | not) then error("unknown unit: " + $unit) else
  ([edges($deps; ["requires", "wants", "binds-to"])] | sort_by(.from, .to, .kind)) as $edges |
  (if $focus == null then $manifest.units else reachable($focus; $edges; $reverse) end) as $include |
  {default: $manifest.default, focus: $focus,
   nodes: [$manifest.units | to_entries[] | select($include[.key]) |
           {name: .key, kind: .value.kind, boot: .value.boot, description: (.value.description // "")}],
   edges: [$edges[] | select($include[.from] and $include[.to])]} |
  if $format == "dot" then
    "digraph nixith {",
    (.nodes[] | "  \(.name | @json)" + (if .boot then " [style=bold]" else "" end) + ";"),
    (.edges[] | "  \(.from | @json) -> \(.to | @json) [label=\(.kind | @json)];"),
    "}"
  elif $format == "text" then
    "Default target: \(.default)",
    (if .focus then "\(if $reverse then "Dependents" else "Dependencies" end) of \(.focus)" else "Service graph" end),
    "\(.nodes | length) units · \(.edges | length) dependency edges\n",
    (if .edges == [] then "No dependency edges." else
      (.edges[] | "\(.from)  ──\(.kind)──▶  \(.to)") end)
  else tojson end
end
