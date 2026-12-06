# Commit DAG Complexity and Software Quality

This PhD studies how the structure of a Git commit history changes over time and whether that structure is associated with software defects. The aim is to find out whether branching, merging and other graph properties help explain differences in defect rates beyond project size and development activity.

## 1. Repository mining

The application clones GitHub repositories and collects data in PostgreSQL.

| Data | What is collected |
|---|---|
| Commits | Commit hashes, parent hashes, author and committer dates |
| Issues | Labels, creation and closing dates, status |
| Pull requests | Creation and merge dates, code changes, reviews |
| Releases | Tags, release dates, commits between releases |
| Commit comments | Discussions attached to commits |
| CI/CD | Workflow results and execution times |

Links between commits, pull requests and issues are stored separately. They allow us to trace a reported bug to the commits that fixed it.

## 2. Commit DAG construction

Each commit is a node. Each connection from a parent commit to its child is a directed edge.

The graph contains all commits reachable from the captured default-branch HEAD. The branch name, HEAD hash and capture date are stored so that the source of each graph is known.

At commit level, the application measures:

- Number of parents, children, ancestors and descendants.
- Depth: the longest path from a root to a commit, measured in edges.
- First-parent path length and branching structure.
- Time differences between related commits.
- Number of commits and merges during the preceding 7, 30 and 90 days.

## 3. Quarterly DAG measurements

To study changes over time, we build a cumulative graph for each completed calendar quarter. Each graph contains commits from the captured history with committer dates before the end of that quarter. Only edges between included commits are retained.

All quarterly graph measurements are calculated from that quarter's graph, not copied from the complete graph.

| Measurement | Meaning |
|---|---|
| Graph size | Number of commits and edges |
| Roots and leaves | Commits without parents and commits without children |
| Branching | Number and proportion of commits with more than one child |
| Merging | Number and proportion of commits with more than one parent |
| Connectivity | Number of edges per commit; average and maximum numbers of parents and children |
| Depth | Mean, median, 90th and 95th percentiles, and maximum depth |
| Growth | New commits and edges per quarter and changes from the previous quarter |
| Child timestamp spread | Time between the earliest and latest commits that share the same immediate parent |
| Merge timestamp difference | Time from the second parent's timestamp to the merge commit's timestamp. In a normal two-parent merge, the second parent is the tip of the branch being merged in. |
| Pull request duration | Time from opening a pull request to merging it |

The timing measurements describe development activity and timestamp behaviour; they are not all measures of graph complexity.

The current snapshot method uses commit dates from the captured history. It does not establish which commits were already reachable from the default branch on each historical date. Historical branch membership must be checked before interpreting the snapshots as exact past branch states.

## 4. Comparing graph structures

Six structural features are prepared for clustering: proportions of branch points, merges, roots and leaves, average number of children at branch points, and average number of parents at merges.

The SQL script standardizes these features for snapshots containing at least 1,000 commits. The next step is to identify groups of similar graph structures and examine how projects move between them over time.

## 5. Measuring defects with SZZ

SZZ is used to estimate which commits introduced bugs.

1. Find issues labelled as bugs.
2. Follow their links to merged pull requests and fixing commits.
3. For each fixing commit with one parent, find the lines that were deleted or replaced.
4. Use Git blame to find the earlier commits responsible for those lines.
5. Exclude candidates dated after the bug was reported.

The result is a set of candidate bug-introducing commits, not confirmed defects. A candidate can appear in several SZZ records, so the number of records is not the number of bugs.

## 6. Relating DAG structure to defects

The planned analysis dataset will contain one row per repository and quarter.

| Data | Period |
|---|---|
| DAG structure and development activity | Quarter t |
| Number of distinct candidate bug-introducing commits | Quarter t+1 |
| Proportion of new commits identified as candidate bug-introducing commits | Quarter t+1 |

The analysis will compare graph structures and defect rates, accounting for commit volume, project age, repository differences and time. Alternative time windows and defect measures will be used to check whether the results are consistent.

## SQL pipeline

| Script | Purpose |
|---|---|
| [build_quarterly_dag_snapshots.sql](sql/run/build_quarterly_dag_snapshots.sql) | Build quarterly graphs |
| [extract_quarterly_dag_features.sql](sql/run/extract_quarterly_dag_features.sql) | Calculate structural and growth measures |
| [extract_quarterly_dag_advanced_features.sql](sql/run/extract_quarterly_dag_advanced_features.sql) | Calculate depth and timing measures |
| [validate_quarterly_dag_snapshots.sql](sql/get/validate_quarterly_dag_snapshots.sql) | Check snapshot and feature consistency |
| [prepare_dag_clustering_features.sql](sql/run/prepare_dag_clustering_features.sql) | Prepare features for clustering |

## Current progress

The repository mining, DAG construction, quarterly feature extraction, snapshot validation and SZZ implementation are complete. Clustering features can be generated with SQL.

The current dataset contains 255 quarterly snapshots from Mockito, Requests, scikit-learn and TypeScript. SZZ has produced 4,446 records from the first three repositories. TypeScript's missing SZZ results are still under investigation.

Remaining work: check historical branch membership, complete defect-data coverage, cluster graph structures, build the combined quarterly dataset, and carry out the statistical analysis and robustness checks.

## Implementation

Java, Spring Boot, JGit, PostgreSQL and SQL.

Further details: [data provenance](docs/DATA_PROVENANCE.md), [graph provenance](docs/GRAPH_PROVENANCE.md), [historical graph metrics](docs/GRAPH_METRIC_SCOPE.md), [SZZ](docs/SZZ.md).
