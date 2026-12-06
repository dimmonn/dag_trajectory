# Commit DAG Research Workflow

## Scope and current state

The repository implements a pipeline from GitHub repository data to quarterly commit-DAG measurements and SZZ-derived defect data. The main research object is the **commit DAG over time**. SZZ supplies defect-related outcomes; it is not the research subject. Historical measurements use the Git committer timestamp, while author time is stored separately. Root graph captures also retain the default branch, exact captured HEAD SHA and analysis time. citeturn941581view1turn941581view3

The currently reported dataset contains **255 quarterly snapshots across four repositories**. The currently reported SZZ export contains **4,446 rows across three repositories**; TypeScript has no persisted SZZ rows and is still under investigation. These counts are reported by the project and were not reproduced against the PostgreSQL database during this source-code review. citeturn941581view0

The source review below uses files directly resolved from the `main` branch. GitHub directory enumeration was not available through the research interface, so the entity and SQL sections list only files that could be directly verified. I do not add guessed filenames.

## Data mined and stored

The verified JPA entities under `com.uj.graph.dag_trajectory.entity` are the following.

| Entity | Stored data | Relationship / use |
|---|---|---|
| `CommitEntity` | project reference, commit SHA, author time, committer time, parent count, additional merge-parent count, merge flag | Core Git commit record. `(project_ref, commit_hash)` is unique. citeturn264749view0 |
| `IssueEntity` | issue number, title, URL, state, creation/close times, time to close, comment count, related PR count, resolved flag, label count | Repository issue record. Used by issue labels and SZZ. citeturn761808view0 |
| `IssueLabelEntity` | issue, raw label name, normalized `IssueLabelCategory` | Many-to-one to `IssueEntity`. `BUG` labels are the starting point for SZZ. citeturn264749view2turn432568view4 |
| `PullRequestEntity` | PR number, title, URL, state, creation/merge times, time to merge, review/comment counts, additions, deletions, changed files | Repository PR record. Creation and merge timestamps are also used for quarterly PR-cycle-time measurements. citeturn761808view1 |
| `ReleaseEntity` | GitHub release ID, name, tag, URL, creation/publication times, draft/prerelease state, author, days and commits since previous release | Optionally points to a `CommitEntity`. Stores release-level project evolution data. citeturn761808view2 |
| `CommitCommentEntity` | commit SHA, project, URL, body, author, creation time, related PR/issue numbers, body length, sentiment score, bot flag | Commit-level discussion metadata. citeturn264749view5 |
| `CommitCICDEntity` | commit SHA, workflow name/URL, run status/conclusion, start/end times, duration, success, attempt numbers | CI/CD information attached to commits. citeturn761808view3 |
| `CommitIssueEntity` | commit SHA plus a copied issue record | Denormalized commit-to-issue data including issue timing, state and counts. citeturn761808view4 |
| `CommitPullRequestEntity` | commit SHA plus a copied PR record | Denormalized commit-to-PR data including PR timing and change size. citeturn761808view5 |
| `CommitIssueLinkEntity` | `CommitEntity` + `IssueEntity` | Explicit many-to-many link table between commits and issues. citeturn264749view11 |
| `CommitPullRequestLinkEntity` | `CommitEntity` + `PullRequestEntity` | Explicit many-to-many link between commits and PRs. Used directly by SZZ and PR-cycle-time extraction. citeturn264749view12turn432568view4 |
| `PullRequestIssueLinkEntity` | `PullRequestEntity` + `IssueEntity` | Explicit PR-to-issue link. Used to connect BUG issues to merged PRs for SZZ. citeturn264749view10turn432568view4 |
| `ProjectGraphEntity` | `project_ref`, serialized graph JSON, optional `source_project_ref` | Stores complete graph captures and derived subgraphs. `source_project_ref = NULL` identifies root graphs. citeturn264749view13turn432568view6 |
| `BugIntroducingCommitEntity` | project, issue, fixing commit SHA, blamed commit SHA/time, file path, attributed deleted-line count, algorithm, generation time | Final persisted SZZ candidate record. Unique at project + issue + fixing commit + candidate BIC + file. citeturn761808view6 |

The two denormalized classes, `CommitIssueEntity` and `CommitPullRequestEntity`, coexist with the normalized `IssueEntity`/`PullRequestEntity` records and explicit link tables. For the longitudinal research dataset, the normalized tables and link entities are preferable because they preserve one issue/PR identity and explicit relationships. citeturn761808view4turn761808view5turn264749view11turn264749view12

`ProjectGraphEntity` stores the serialized `GithubProjectAnalysis`. `DatabaseGithubProjectGraphStore` preserves `projectRef`, owner, repository name, cloned path, commits, default branch, captured HEAD SHA and analysis timestamp when it saves the graph. Root graphs are selected by `sourceProjectRef IS NULL`. citeturn432568view6

## Commit DAG measurements

`CommitGraphMetricsCalculator` converts commit snapshots into `CommitNode` objects. Each node is evaluated from its parent relationships, derived child relationships and committer timestamps. The root-graph values describe the complete captured graph. They must not be treated as historical values because later descendants can change child-, descendant- and branch-related measurements. Historical values must be recomputed after applying a cutoff. citeturn822189view0turn941581view2

The calculator produces these actual commit-level metrics:

| Metric | Exact meaning in the implementation |
|---|---|
| `parentCount` | Number of direct parents of the commit. |
| `mergeParentCount` | `max(0, parentCount - 1)`. |
| `childCount` | Number of commits that directly name this commit as a parent. |
| `graphDepth` | Root = `0`; otherwise `max(parent depth) + 1`. |
| `firstParentDistance` | Number of first-parent links followed backwards until the chain reaches a root, missing node or already-known distance. |
| `ancestorCount` | Number of distinct commits reachable by repeatedly following parent links. |
| `descendantCount` | Number of distinct commits reachable by repeatedly following child links. |
| `subtreeSize` | `descendantCount + 1`. |
| `primaryParentLagSeconds` | Non-negative difference between this commit's timestamp and its first parent's timestamp. |
| `ancestorSpanSeconds` | Non-negative difference between this commit and the earliest timestamp found in its ancestor history. |
| `childLagSeconds` | Smallest non-negative timestamp difference to any direct child; `0` when no usable child exists. |
| `branchPoint` | `true` when `childCount > 1`. |
| `branchDepth` | Number of first-parent steps backwards until a root/missing node or a first parent that itself has more than one direct child. |
| `branchWidth` | Equal to direct `childCount`. |
| `branchLifetimeSeconds` | Difference between this commit's timestamp and the latest timestamp among its descendants. |
| `branchDivergenceSpanSeconds` | Latest direct-child timestamp minus earliest direct-child timestamp. |
| `commitsIn7d` | Number of commits in the inclusive 7-day window ending at this commit. |
| `commitsIn30d` | Same for 30 days. |
| `commitsIn90d` | Same for 90 days. |
| `mergeCommitsIn7d` | Commits with more than one parent in the same 7-day window. |
| `mergeCommitsIn30d` | Same for 30 days. |
| `mergeCommitsIn90d` | Same for 90 days. |

The construction of the first set of metrics is visible in `toCommitNode()`. citeturn822189view0 The graph-depth, first-parent, ancestor, branch-depth and descendant calculations are implemented explicitly in the calculator. citeturn566348view0turn566348view1turn566348view2 The timestamp and activity measurements are also calculated directly from commit times and parent/child relationships. citeturn566348view3turn566348view4

For historical analysis, `sliceByCutoff()` keeps commits whose `committedAt` is strictly before the cutoff and removes parent edges whose parent is outside that selected set. The project documentation requires metrics to be rebuilt from that induced graph rather than copied from the final graph. citeturn822189view0turn941581view2

The quarterly SQL additionally produces snapshot-level measurements. `extract_quarterly_dag_features.sql` calculates:

| Quarterly variable | Calculation |
|---|---|
| `commit_count` | Number of commits currently in the snapshot. |
| `edge_count` | Number of parent→child edges in the snapshot. |
| `root_count` | Commits with zero snapshot parents. |
| `leaf_count` | Commits with zero snapshot children. |
| `branch_point_count` | Commits with more than one direct child. |
| `merge_commit_count` | Commits with more than one parent. |
| `avg_parent_count`, `max_parent_count` | Distribution of direct parents. |
| `avg_child_count`, `max_child_count` | Distribution of direct children. |
| `branch_point_rate` | `branch_point_count / commit_count`. |
| `merge_rate` | `merge_commit_count / commit_count`. |
| `edges_per_commit` | `edge_count / commit_count`. |
| `roots_per_1000_commits` | `root_count × 1000 / commit_count`. |
| `quarter_new_commit_count` | Commits whose timestamp is inside that quarter. |
| `quarter_new_edge_count` | Increase in cumulative edge count since the previous snapshot. |
| `new_commits_share` | New commits divided by cumulative snapshot commits. |
| `new_edges_per_new_commit` | New edges divided by new commits. |
| `commit_growth_rate` | Current quarter's new commits relative to previous quarter's new commits, minus one. |
| `edge_growth_rate` | Current quarter's new edges relative to previous quarter's new edges, minus one. |

These fields and formulas are defined directly in `sql/run/extract_quarterly_dag_features.sql`. citeturn753881view1

`extract_quarterly_dag_advanced_features.sql` adds four groups of measurements. First, it recalculates depth using only snapshot edges, with root depth `0` and every other node `max(parent depth) + 1`, then stores mean, p50, p90, p95 and maximum. citeturn822189view3turn508135view0 Second, for each branching commit it calculates **latest direct-child timestamp minus earliest direct-child timestamp**, then stores p50 and p90. This is the time separation between the direct children of the same commit; it is not branch lifetime. citeturn508135view0 Third, for a merge it calculates **merge commit timestamp minus second-parent timestamp** and stores p50/p90 of non-negative values plus the number of negative timestamp anomalies. It is explicitly diagnostic and is not branch lifetime or PR duration. citeturn508135view1 Fourth, PR duration is simply **merged timestamp minus created timestamp** for PRs merged during the quarter, again with p50, p90 and negative-value anomaly counts. citeturn508135view1turn508135view2

## SQL dataset construction

The verified execution chain is straightforward.

`sql/run/build_quarterly_dag_snapshots.sql` is the first derived-data stage. It creates and rebuilds `dag_source_commits`, `dag_source_edges`, `dag_snapshots`, `dag_snapshot_commits` and `dag_snapshot_edges`. It extracts commits from root `project_graphs.graph_json`, expands the stored parent arrays into parent→child edges, generates completed-quarter cutoffs, includes commits with `commit_time < cutoff_at`, keeps only edges whose two endpoints exist in the snapshot, and updates snapshot commit/edge counts. citeturn153149view0

`sql/run/extract_quarterly_dag_features.sql` runs after the snapshot tables exist. It rebuilds `dag_snapshot_features` from `dag_snapshots`, `dag_snapshot_commits` and `dag_snapshot_edges`. This is the basic quarterly structural dataset: size, roots/leaves, branch points, merges, degrees, rates and quarter-over-quarter activity/growth. citeturn753881view1

`sql/run/extract_quarterly_dag_advanced_features.sql` runs after the snapshot tables exist. It rebuilds `dag_snapshot_advanced_features`. Its inputs are the snapshot tables plus `dag_source_edges`, `dag_source_commits`, `commits`, `commit_pull_request_links` and `pull_requests`. It recomputes depth, calculates direct-child timestamp spread, merge counts, second-parent timestamp differences and PR duration. citeturn822189view3turn508135view2

`sql/get/validate_quarterly_dag_snapshots.sql` is validation, not feature extraction. It checks that no commit is at or after a snapshot cutoff, every snapshot edge has both endpoints, stored parent counts match snapshot edges, snapshot metadata counts match materialized rows, all source edges whose endpoints are present are represented, advanced depth is snapshot-recomputed and complete, every snapshot has one advanced-feature row, and PR-duration observation/anomaly counters are not negative. The script states that these checks should return zero violations. citeturn822189view2

The practical order is therefore:

`project_graphs`  
→ `build_quarterly_dag_snapshots.sql`  
→ `extract_quarterly_dag_features.sql`  
→ `extract_quarterly_dag_advanced_features.sql`  
→ `validate_quarterly_dag_snapshots.sql`  
→ join quarterly graph features with quarterly quality outcomes.

The first three scripts create or rebuild derived tables; the last one checks them. citeturn153149view0turn753881view1turn508135view2turn822189view2

Only `sql/get/validate_quarterly_dag_snapshots.sql` could be directly resolved from `sql/get/` during this review. I therefore cannot truthfully enumerate additional files in that directory from the available source interface. They should be added to this document only after their exact filenames and contents are retrieved; they should not be reconstructed from memory or guessed.

## SZZ and the quality outcome

`SzzAnalysisService` operates only on root repository graphs. It selects distinct issues with an `IssueLabelCategory.BUG` label and removes BUG issues without a creation timestamp from attribution. It then follows `PullRequestIssueLinkEntity` records, keeps merged PRs, follows `CommitPullRequestLinkEntity` records and builds fixing-commit candidates. citeturn432568view4

For each fixing commit, the implementation calls `SzzLineBlamer`. Only commits with exactly one parent are analyzed. The parent is diffed against the fixing commit; deleted or replaced pre-fix lines are blamed against the parent version of the file. A blamed commit is discarded for a particular issue when its committer timestamp is later than the issue creation timestamp. citeturn822189view1turn432568view4

The persisted unit is:

`project + bug issue + fixing commit + candidate bug-introducing commit + file`

`deleted_lines` stores the number of deleted/replaced lines attributed to that candidate commit in that file. The algorithm identifier is `SZZ_LINE_BLAME_V2`. citeturn761808view6turn822189view1

A raw SZZ row therefore must **not** be used as “one bug”. One candidate commit can produce several rows because the same candidate can be associated with multiple files, fixing commits or issues. The analysis dataset should derive explicit outcomes from these rows rather than use the raw row count by default. This follows directly from the persisted key and row definition. citeturn761808view6turn822189view1

For this PhD, the useful derived quarterly quality variables are:

| Outcome | Construction |
|---|---|
| `bic_commit_count` | Number of distinct `bic_commit_hash` values whose candidate commit timestamp falls in the outcome quarter. |
| `bic_rate` | `distinct BIC commits / commits in that outcome quarter`. |
| `szz_bug_issue_count` | Number of distinct BUG issues represented by SZZ candidates for the defined outcome period. |
| `szz_row_count` | Raw persisted rows; retain as a diagnostic only. |

The first two should be the main defect-related outcomes. The third provides an issue-level alternative. The fourth measures SZZ relationship volume, not defect incidence.

TypeScript must remain excluded from the primary SZZ-based model until its missing output is explained, or it must be represented explicitly as missing quality data. A repository with no persisted SZZ rows cannot automatically be assigned `bic_count = 0`; the project currently reports that TypeScript has unresolved SZZ coverage. citeturn941581view0

## Dataset to complete the PhD

The final analysis table should have **one row per repository and graph quarter**. This matches the grain already produced by `dag_snapshot_features` and `dag_snapshot_advanced_features`, both of which use a unique `(project_ref, quarter_start)` observation. citeturn753881view1turn822189view3

Each row should contain three groups of data:

| Group | Variables |
|---|---|
| DAG state at quarter `t` | depth statistics, branch-point count/rate, merge count/rate, parent/child-degree measures, edge density, direct-child timestamp spread, second-parent timestamp difference |
| Development activity at `t` | new commits, new edges, PR duration, project age and other available activity counts |
| Quality outcome after `t` | distinct candidate BIC count/rate and distinct SZZ-linked bug issues during the defined future period |

The temporal join must keep the graph state before the outcome. A direct first analysis is:

`DAG features in quarter t → candidate BICs in quarter t+1`

Do not assign SZZ data by the quarter when SZZ was executed. Use the candidate commit timestamp stored in `BugIntroducingCommitEntity` to place the candidate BIC in its historical quarter. citeturn761808view6

The primary dataset-building work still required is concrete:

1. Resolve TypeScript SZZ and record whether the run fails, succeeds with zero candidates, or loses candidates at one of the BUG issue → merged PR → fixing commit → blame stages. The implementation already exposes the relevant counts such as missing issue dates, analyzed fixes, skipped non-single-parent fixes and excluded post-report attributions. citeturn432568view4
2. Create a quarterly SZZ outcome table with distinct candidate BIC hashes, distinct linked BUG issues and raw SZZ row count.
3. Join outcome quarter `t+1` to DAG-feature quarter `t` by `project_ref`.
4. Drop or mark quarters for which the required future quality-observation window is not complete.
5. Keep both raw counts and rates. In particular, retain commit volume so that a larger repository is not compared with a smaller repository only through cumulative counts.
6. Inspect correlations among DAG predictors before modelling. Depth, commit count, edge count and ancestor-related measurements can move together mechanically.
7. Fit a longitudinal count model for `bic_commit_count`; use outcome-quarter commit volume as exposure/offset when modelling a defect-introduction rate. Include repository identity and calendar/project-time terms. Test overdispersion before choosing Poisson versus negative-binomial form.
8. Run the same model with `bic_rate`, distinct SZZ-linked BUG issues and alternative future windows as robustness checks.
9. Run the analysis once with the basic quarterly features and once with the advanced features. Do not put every correlated metric into a single model.
10. Report the results as associations between earlier DAG measurements and later SZZ-derived defect indicators. The current implementation and data are observational; no intervention or causal identification is present in the repository.

One additional historical-snapshot check remains important. `build_quarterly_dag_snapshots.sql` currently selects commits by `commit_time < cutoff_at` from the final captured root graph. citeturn153149view0 This reconstructs a timestamp-cut graph, but it does not by itself prove that every selected commit was reachable from the default branch at that historical date. The next snapshot revision should therefore store or reconstruct a historical cutoff HEAD and retain only its ancestors. This is a **proposed correction**, not functionality currently demonstrated by `build_quarterly_dag_snapshots.sql`.

The completed research pipeline is therefore:

`GitHub entities`  
→ `root commit DAG`  
→ `commit-level DAG metrics`  
→ `quarterly DAG snapshots`  
→ `quarterly structural and timing features`  
→ `validated snapshots`  
→ `SZZ candidate bug-introducing commits`  
→ `quarterly quality outcomes`  
→ `lagged repository-quarter panel`  
→ `longitudinal statistical analysis`  
→ `robustness checks`.

The repository already implements the pipeline through quarterly feature extraction, validation and SZZ candidate generation. citeturn153149view0turn753881view1turn508135view2turn822189view2turn432568view4 The remaining PhD work is to finish quality-data coverage, construct the time-aligned panel, perform the statistical analysis and document sensitivity to outcome definition, lag length, repository size, timestamp anomalies and historical snapshot construction.
