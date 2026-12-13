# Merge-level research pilot

Research question: among recorded two-parent integrations on the captured first-parent history, do pre-integration graph characteristics provide information about subsequent defect evidence beyond the size of the integrated change?

This is a pilot dataset, not a causal study or a validated prediction model.

## Run

Requires Python 3.10+, Git, psql, the existing PostgreSQL database and a full local clone. No application restart or quarterly SQL rebuild is required. Set DATABASE_URL to your existing PostgreSQL connection URI. Use the same clone and project reference as ingestion.

Start with scikit-learn (the project with the largest previously observed SZZ coverage). Confirm that graph capture, issue metadata and a successful SZZ run cover the requested observation period. The script cannot independently certify SZZ completeness.

```bash
export DATABASE_URL='postgresql://USER:PASSWORD@localhost:5432/DB'
python3 scripts/build_merge_pilot.py \
  --project-ref 944308d2-d6d6-3fd8-89d2-3e4381f6994d \
  --repo "$HOME/.dag_trajectory/repos/scikit-learn/scikit-learn" \
  --start 2020-01-01 --end 2022-01-01 \
  --observed-through 2023-01-01 --followup-days 180 \
  --output export/scikit-learn-merge-pilot.csv \
  > scikit-learn-merge-pilot-audit.json
```

All date boundaries are UTC and exclusive at the end. Adjust the clone path and database URI to your installation. The chosen dates are illustrative pilot parameters, not an empirically validated optimum.

## What a row represents

One two-parent merge on the first-parent chain of the stored capture HEAD. Merges without divergence, without exactly one merge base, with negative base-to-merge timestamp differences or without complete follow-up are excluded and counted. This chain is observable in the captured graph, not proof of historical default-branch membership.

| Field group | Definition |
|---|---|
| Identity | Project, repository, capture HEAD, merge SHA, timestamp, ordered parents and unique merge base. |
| Exclusive commits | Ancestors reachable from one parent but not the other, including that parent when exclusive. |
| Nested merges | Commits with multiple parents within each exclusive set. |
| Base-to-merge seconds | Merge committer timestamp minus merge-base committer timestamp; not actual branch lifetime. |
| Changed paths per side | Paths with a net tree difference from the merge base to that parent. Renames treated as deletion/addition; cancelled edits are not counted. |
| Overlapping paths | Intersection of those two path sets; not proof of a conflict. |
| Integrated change | Net diff from first parent to merge result: changed paths, text lines added/deleted, binary path count. |
| Outcome | Distinct SZZ candidate hashes among commits newly reachable via the second parent plus the merge itself, where linked issue report and fixing commit timestamps both fall in the follow-up window. Distinct linked issue count and binary indicator also exported. |

No positive outcome means no qualifying evidence was observed, not proof of defect-free code. The program refuses projects with no SZZ rows or unresolved SZZ report/fix times. Nonempty SZZ results are not a guarantee of complete coverage. Fix timestamps are commit timestamps, not independently verified integration times.

## Inspect before modelling

Send the generated CSV and audit JSON for inspection. Check exclusion counts, number of rows with positive outcomes, date coverage and distributions. Manually compare selected merge rows against Git history. Check whether SZZ coverage and merge policies differ by period and whether merge-level outcomes are systematically missed. SZZ skips multi-parent fixing commits. Nested merges, different workflows and unequal observation quality can affect results.

The primary comparison will use integrated change size and project/time context as the baseline, then add a small set of nonredundant structural measurements. Use earlier periods for training and later periods for evaluation, with outcome windows ending before the evaluation boundary. First assess outcome prevalence and sample size; no modelling is performed by this script.

The script only reads the database and Git objects. It writes a new CSV and prints a JSON audit to stdout. No ingestion tables are altered.
