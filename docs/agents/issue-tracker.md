# Issue tracker: GitHub

Read when creating, reading or closing issues.

- File only into the user's own repo; confirm the target before the first create if it is not theirs.
- Close = explanation comment first, then close.
- Sub-issues (older gh): POST repos/maazsurti/Quill/issues/<parent>/sub_issues with the child database id; without sub-issues, put Part of #<parent> at the top of the child body.
- Blocking (older gh): POST repos/maazsurti/Quill/issues/<child>/dependencies/blocked_by with the blocker database id (gh api repos/maazsurti/Quill/issues/<n> --jq .id). Fallback: Blocked by: #n line; unblocked when every blocker closed.
- Count open blockers: gh api repos/maazsurti/Quill/issues/<n> --jq .issue_dependencies_summary.blocked_by (0 means startable).
- PRs as a request surface: no.

## Wayfinding

Used by the wayfinder skill (~/.agents/skills/wayfinder).

- Map: one wayfinder:map issue; its child issues are the tickets.
- Child tickets carry wayfinder:<type> labels and are assigned when claimed.
- Frontier: open children with no open blocker and no assignee; first in map order wins.
- Claim is the first write.
- Resolve: comment, close, append a pointer to the map.
