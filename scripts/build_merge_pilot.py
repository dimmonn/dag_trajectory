#!/usr/bin/env python3
"""Read-only merge-level pilot using the stored graph and local Git objects."""
import argparse
import csv
import datetime as dt
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
from collections import defaultdict

def run(args, cwd=None):
    return subprocess.check_output(args, cwd=cwd, env={**os.environ, "GIT_NO_REPLACE_OBJECTS": "1"}, stderr=None)

def git(repo, *args):
    return run(["git", "-c", "core.quotepath=false", *args], repo)

def db(query):
    return json.loads(run(["psql", os.environ["DATABASE_URL"], "-X", "-qAt",
                           "-v", "ON_ERROR_STOP=1", "-c",
                           "BEGIN READ ONLY; " + query + "; COMMIT;"]).decode())

def diff(repo, a, b):
    # Disable renames consistently; paths represent tree entries, not file identity.
    raw = git(repo, "diff", "--no-ext-diff", "--no-textconv", "--no-renames",
              "--numstat", "-z", a, b, "--")
    paths, added, deleted, binary = set(), 0, 0, 0
    for entry in raw.split(b"\0"):
        if not entry:
            continue
        x, y, path = entry.split(b"\t", 2)
        paths.add(path)
        if x == b"-" or y == b"-":
            binary += 1
        else:
            added += int(x)
            deleted += int(y)
    return paths, added, deleted, binary

def side(repo, a, b):
    lines = git(repo, "rev-list", "--parents", a, "--not", b).decode().splitlines()
    return {line.split()[0] for line in lines}, sum(len(line.split()) > 2 for line in lines)

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--project-ref", required=True)
    p.add_argument("--repo", required=True, type=Path)
    p.add_argument("--start", required=True, type=dt.date.fromisoformat)
    p.add_argument("--end", required=True, type=dt.date.fromisoformat, help="Exclusive merge date")
    p.add_argument("--observed-through", required=True, type=dt.date.fromisoformat, help="Exclusive evidence cutoff; confirm ingestion and SZZ coverage through this date")
    p.add_argument("--followup-days", type=int, default=180)
    p.add_argument("--output", required=True, type=Path)
    args = p.parse_args()
    if not re.fullmatch(r"[0-9a-fA-F-]{36}", args.project_ref):
        p.error("Expected project UUID")
    if args.start >= args.end or args.followup_days <= 0 or args.end > args.observed_through:
        p.error("Invalid date range or follow-up")
    if args.output.exists():
        p.error("Output already exists; choose a fresh path")
    repo = args.repo.resolve()
    if git(repo, "rev-parse", "--is-shallow-repository").strip() != b"false":
        p.error("Full Git clone required")
    ref = args.project_ref
    # One database statement gives a consistent snapshot of graph and candidate evidence.
    data = db("""SELECT json_build_object(
      'graph', (SELECT jsonb_build_object('head', graph_json::jsonb->>'headSha',
             'captured', graph_json::jsonb->>'analyzedAtEpochSecond',
             'owner', graph_json::jsonb->>'owner', 'name', graph_json::jsonb->>'name')
          FROM project_graphs WHERE source_project_ref IS NULL AND project_ref = '""" + ref + """'),
      'evidence', COALESCE((SELECT json_agg(json_build_array(b.bic_commit_hash,
             b.issue_number, i.created_at, f.committed_at))
          FROM bug_introducing_commits b
          LEFT JOIN issues i ON i.project_ref=b.project_ref AND i.issue_number=b.issue_number
          LEFT JOIN commits f ON f.project_ref=b.project_ref AND f.commit_hash=b.fix_commit_hash
          WHERE b.project_ref='""" + ref + """' AND b.algorithm='SZZ_LINE_BLAME_V2'), '[]'::json))""")
    graph = data["graph"]
    if not graph or not graph["head"] or not graph["captured"]:
        p.error("Stored root graph and capture provenance required")
    def epoch(day):
        return int(dt.datetime.combine(day, dt.time(), dt.timezone.utc).timestamp())
    start, end, cutoff = map(epoch, (args.start, args.end, args.observed_through))
    if cutoff > int(graph["captured"]):
        p.error("Evidence cutoff must not exceed graph capture time")
    if not data["evidence"]:
        p.error("No persisted SZZ evidence for project; missing is not zero")
    evidence = defaultdict(list)
    unresolved = 0
    for sha, issue, reported, fixed in data["evidence"]:
        if reported is None or fixed is None:
            unresolved += 1
            continue
        evidence[sha].append((issue, int(reported), int(fixed)))
    if unresolved:
        p.error(f"{unresolved} SZZ rows lack report/fix time; resolve before pilot")
    head = graph["head"]
    if not re.fullmatch(r"[0-9a-f]{40}", head):
        p.error("Invalid stored HEAD")
    fields = ["project_ref", "repository", "head_sha", "merge_sha", "merge_epoch",
              "first_parent", "second_parent", "merge_base", "first_only_commits",
              "second_only_commits", "first_nested_merges", "second_nested_merges",
              "base_to_merge_seconds", "first_changed_paths", "second_changed_paths",
              "overlapping_paths", "integrated_changed_paths", "integrated_additions",
              "integrated_deletions", "integrated_binary_paths", "followup_days",
              "candidate_bic_commits", "candidate_bug_issues", "has_candidate_bic"]
    audit = defaultdict(int)
    # First-parent chain is a non-overlapping sequence of newly reachable commits.
    # Do not use --since: non-monotone timestamps can otherwise hide eligible merges.
    lines = git(repo, "rev-list", "--first-parent", "--merges", "--timestamp", "--parents", head).decode().splitlines()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", newline="", dir=args.output.parent, delete=False) as out:
        tmp = Path(out.name)
        try:
            writer = csv.DictWriter(out, fieldnames=fields)
            writer.writeheader()
            for line in lines:
                ts, merge, *parents = line.split()
                ts = int(ts)
                if not start <= ts < end:
                    continue
                audit["in_date_range"] += 1
                if len(parents) != 2:
                    audit["excluded_non_two_parent"] += 1
                    continue
                deadline = ts + args.followup_days * 86400
                if deadline > cutoff:
                    audit["excluded_incomplete_followup"] += 1
                    continue
                a, b = parents
                # --first-parent affects traversal, not the stored parent list.
                actual = git(repo, "show", "-s", "--format=%P", merge).decode().split()
                if actual != parents:
                    raise RuntimeError("Parent-list mismatch for " + merge)
                bases = git(repo, "merge-base", "--all", a, b).decode().split()
                if len(bases) != 1:
                    audit["excluded_multiple_bases"] += 1
                    continue
                base = bases[0]
                left, ln = side(repo, a, b)
                right, rn = side(repo, b, a)
                if not left or not right:
                    audit["excluded_no_divergence"] += 1
                    continue
                base_ts = int(git(repo, "show", "-s", "--format=%ct", base))
                if base_ts > ts:
                    audit["excluded_negative_base_lag"] += 1
                    continue
                lp, _, _, _ = diff(repo, base, a)
                rp, _, _, _ = diff(repo, base, b)
                paths, additions, deletions, binary = diff(repo, a, merge)
                # Only commits newly reachable from the second parent (plus merge).
                # Existing first-parent commits are not attributed to this integration.
                hits, issues = set(), set()
                for sha in right | {merge}:
                    for issue, report, fix in evidence.get(sha, ()):
                        if ts <= report <= fix < deadline:
                            hits.add(sha)
                            issues.add(issue)
                writer.writerow(dict(zip(fields, [
                    ref, graph["owner"] + "/" + graph["name"], head, merge, ts,
                    a, b, base, len(left), len(right), ln, rn, ts-base_ts,
                    len(lp), len(rp), len(lp & rp), len(paths), additions, deletions,
                    binary, args.followup_days, len(hits), len(issues), int(bool(hits))
                ])))
                audit["written"] += 1
            out.flush()
        except BaseException:
            tmp.unlink(missing_ok=True)
            raise
    if not audit["written"]:
        tmp.unlink(missing_ok=True)
        p.error("No eligible merges: " + json.dumps(audit))
    # Refuse to overwrite even if another process created the destination.
    try:
        os.link(tmp, args.output)
    finally:
        tmp.unlink(missing_ok=True)
    print(json.dumps({"project_ref": ref, "graph": graph, "start": str(args.start),
                      "end": str(args.end), "observed_through": str(args.observed_through),
                      "followup_days": args.followup_days, "szz_rows": len(data["evidence"]),
                      "counts": dict(audit)}, indent=2))

if __name__ == "__main__":
    main()
