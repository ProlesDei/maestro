def normalized: ascii_downcase | gsub("\\s+"; " ") | sub("^ "; "") | sub("[. ]+$"; "");
def field($label):
  [capture(" " + $label + ":\\s*(?<value>.*?)(?= (Invariant|Sweep|Fix):|$)").value | normalized][0];

.[]
| select(.created_at >= $since)
| select((.author_association | IN("OWNER", "MEMBER", "COLLABORATOR")) or (.user.login == $me and $me != ""))
| (.html_url | capture("^(?<pr>.+/pull/[0-9]+)#issuecomment-[0-9]+$").pr) as $pr
| (.body | split("\n") | map(sub("\r$"; "")) | map(select(test("\\S") and (test("^\\s*```") | not)))) as $lines
| select(($lines[0] // "" | sub("^[\\s*_#`]+"; ""))
    | test("^(Kickback: (?!QA fail)|Rereview: [0-9]+ blockers? at |Review: (NO-GO|blockers)\\b|NO-GO\\b|Escalation: review at .+: round cap)"))
| $lines[]
| capture("^- F[0-9]+ \\[blocker(?:, [^\\]]+)?\\] (?<file>.+?)(?::[0-9]+)?(?: \\((?<class>[^)]+)\\))?: (?<detail>.+)$")
| (.detail | field("Invariant") // field("Sweep")) as $rule
| {pr: $pr, file, pattern: (if ($rule // "") != "" then $rule
    else .file + " | " + (.class // (.detail | normalized)) end)}
