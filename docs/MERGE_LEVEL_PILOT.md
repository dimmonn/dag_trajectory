# Merge-level research pilot

Research question: among recorded two-parent merges, does the structure of the histories being integrated provide information about subsequent defect evidence beyond the size of the integrated code change?

## Run the pilot

Use the existing PostgreSQL database and full local Git clone. Check that each repository has completed SZZ analysis and that issue and fixing-commit data cover the observation period. Nonempty SZZ results alone do not guarantee coverage.

1. Run [build_merge_pilot_features.sql](../sql/run/build_merge_pilot_features.sql) in your PostgreSQL client. Run the entire script in one session. Its parameters select up to 100 merges per root repository dated 2020–2021, using a 180-day follow-up and an exclusive evidence cutoff of 2023-01-01. All root graphs are discovered automatically. Edit the parameters at the top for a different period or sample size.
2. Start the updated Spring Boot application, connected to the same database. The local clone must be available under the configured `github.clone.root`.
3. Extract the missing code-change measurements:

```bash
curl -f -X POST \
  http://localhost:8080/github-projects/merge-pilot/code-changes
```

The batch response reports success, failure and skipped projects separately. Check it before exporting. A single-project endpoint remains available for retries.

4. Run [validate_merge_pilot.sql](../sql/get/validate_merge_pilot.sql). Check that the current HEAD matches, eligible merges have code-change measurements, and the anomaly query returns no rows. Inspect the exclusion and positive-outcome counts.
5. Run [export_merge_pilot_dataset.sql](../sql/get/export_merge_pilot_dataset.sql) and export the result grid as CSV using your SQL client. Save the validation results as well. Export excludes projects with incomplete code-change extraction.

No new repository mining or quarterly snapshot rebuild is required. Rebuilding refreshes all derived pilot rows and clears previous pilot code-change measurements. It does not modify ingestion or quarterly snapshot tables. Run the steps sequentially; do not rebuild or refresh ingestion/SZZ while extracting the pilot.

## Measurements

One analysis row represents one eligible two-parent merge on the first-parent chain of the captured HEAD. SQL selects a deterministic hash sample per project before merge eligibility filtering. The first-parent chain is observed in the captured graph, not proof of historical default-branch membership.

| Measurement | Definition |
|---|---|
| Exclusive commits | Commits reachable from one parent but not the other, including that parent if exclusive. |
| Nested merges | Commits with multiple parents within each exclusive set. |
| Base-to-merge seconds | Merge committer timestamp minus the unique merge-base committer timestamp; not branch lifetime. |
| Changed paths per side | Net changed paths between the merge base and each parent. Renames are counted as deletion/addition; cancelled edits are not counted. |
| Overlapping paths | Paths present in both changed-path sets; not proof of a conflict. |
| Integrated change | Net diff between first parent and merge result: changed paths, text lines added/deleted and nontext paths. |
| Defect evidence | Distinct SZZ candidate commits among second-parent-exclusive commits and the merge itself, with both issue report and fixing-commit timestamps in the follow-up window. Distinct linked issues and a binary indicator are also exported. |

SQL records exclusions for non-two-parent merges, incomplete follow-up, absence of a unique merge base, no divergence and negative base-to-merge timestamp differences. The Java service uses JGit only to obtain tree-diff measurements.

## Interpretation

A zero outcome means no qualifying SZZ evidence was observed, not proof of defect-free code. The SQL reports projects with missing SZZ evidence or unresolved report/fix times in merge_pilot_project_status and excludes them from labelled analysis; they are not classified as defect-free. Projects lacking valid graph provenance or sufficient capture history are also reported. Fix timestamps are commit timestamps, not independently verified integration times. The chosen sample size, dates and follow-up are pilot parameters, not validated optimal choices.

Before modelling, inspect the exported rows, exclusion counts, defect evidence and data coverage; manually compare selected merges against Git. The pilot is limited to recorded two-parent merges and SZZ skips multi-parent fixing commits. Results cannot establish a causal effect of graph structure.

The next experiment will compare a baseline using code-change measurements and project/time context with a model that also includes structural measurements, subject to sufficient observations and reliable labels. No statistical model is implemented by this PR.
