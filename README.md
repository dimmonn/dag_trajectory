# Commit DAG Complexity and Software Quality

This repository contains the data pipeline for a PhD study of the relationship between **commit graph structure** and **software quality**.

The study uses GitHub repositories as its empirical data source. It reconstructs each repository's commit history as a directed acyclic graph (DAG), measures graph structure at quarterly points in time, derives defect-related indicators with SZZ, and prepares the data for longitudinal statistical analysis.

## PhD workflow

### 1. Repository selection and data collection

Selected GitHub repositories are cloned and analysed from their upstream default branches. The application collects the commit history and related GitHub data.

The PostgreSQL entity model stores:

- Repository graph captures and commit metadata
- Commit parent relationships
- Issues and issue labels
- Pull requests and links between issues, pull requests, and commits
- Releases
- Commit comments and CI/CD workflow data

Each graph capture records the default branch, the exact head commit SHA, and the capture time. Author and committer timestamps are stored separately. Committer time is used for historical ordering.

### 2. Commit DAG construction

The commit history is converted into a directed acyclic graph:

- A commit is a **node**.
- A parent-to-child relationship is a **directed edge**.

The graph is built from the history reachable from the captured default-branch head. The captured graph is stored with its provenance so that the analysed repository revision can be identified later.

### 3. Graph feature extraction

Graph features describe the size, shape, branching, and merging structure of each commit DAG.

The quarterly feature set includes:

| Feature group | Measurements |
|---|---|
| Graph size | Number of commits and edges |
| Graph structure | Roots, leaves, parent counts, and child counts |
| Branching | Number and rate of commits with multiple children |
| Merging | Number and rate of commits with multiple parents |
| Connectivity | Edges per commit and roots per 1,000 commits |
| Development activity | New commits and edges per quarter; commit and edge growth |
| Graph depth | Mean, median, 90th and 95th percentiles, and maximum depth |

Additional timing features are extracted separately:

- **Child commit time spread:** the time between the earliest and latest direct child commits of a branching commit.
- **Merge timestamp difference:** the difference between a merge commit's committer timestamp and the committer timestamp of its second parent. This is a timestamp comparison, not a measure of branch lifetime.
- **Pull request duration:** the time between a pull request's creation and merge.

These timing features complement the structural metrics; they are not all direct measures of DAG complexity.

### 4. Quarterly historical snapshots

To analyse how graph structure changes over a project's lifetime, the source DAG is reconstructed at quarterly cutoffs.

For each quarter:

1. Include only commits whose committer timestamp is earlier than the quarter's exclusive UTC cutoff.
2. Keep an edge only when both its parent and child commits are present in that snapshot.
3. Recalculate graph features using that snapshot alone.

This point-in-time reconstruction is essential. Metrics calculated on the complete graph can depend on commits added later. Recalculating them within each snapshot prevents future commits from influencing historical measurements.

The SQL pipeline stores the source DAG, snapshot metadata, snapshot commits, snapshot edges, and derived quarterly features in separate tables.

### 5. Defect-related indicators with SZZ

The application implements line-level SZZ using JGit. It does not call an external SZZ package.

The procedure:

1. Selects issues with a `BUG` label and a recorded creation date.
2. Follows links from those issues to merged pull requests.
3. Identifies fixing commits linked to those pull requests and present in the upstream commit DAG.
4. For fixing commits with exactly one parent, examines deleted or replaced lines.
5. Uses Git blame on the pre-fix file to trace those lines to earlier commits.
6. Excludes a blamed commit when its committer timestamp is later than the issue creation date.
7. Stores the resulting candidate attributions, including the issue, fixing commit, blamed commit, file, and number of deleted or replaced lines.

The output consists of **candidate bug-introducing commits**, not confirmed defects or ground truth. SZZ is the operational source of defect-related indicators in this study; the research focus remains the relationship between DAG structure and software quality.

SZZ has known limitations: BUG labels are imperfect, a pull request can contain unrelated commits, merge commits are skipped as fixing commits, and line-level blame can produce false positives. Results must therefore be interpreted as estimates.

### 6. Repository-quarter analysis dataset

Quarterly graph features and SZZ candidate records are aligned by repository and time. The resulting analysis unit is a **repository-quarter**.

The intended longitudinal comparison uses graph measurements from an earlier quarter and defect-related outcomes in a subsequent quarter. This temporal ordering is used to reduce look-ahead bias: information from later commits must not enter an earlier graph observation.

The outcome definition, lag structure, exposure or repository-size controls, and treatment of repositories without SZZ coverage must be fixed and documented before confirmatory modelling.

### 7. Statistical analysis

The empirical analysis examines whether graph complexity is associated with subsequent defect-related indicators. The workflow includes:

- Descriptive statistics and distributions of graph and defect-related measures
- Correlation and exploratory comparisons
- Count-data regression where appropriate
- Repository and time controls
- Sensitivity checks across feature definitions and time lags

The data are observational. Statistical associations do not, on their own, establish that graph complexity causes defects.

## Current dataset status

The current graph dataset covers four repositories:

| Repository | Graph data |
|---|---|
| `mockito/mockito` | Collected |
| `psf/requests` | Collected |
| `scikit-learn/scikit-learn` | Collected |
| `microsoft/TypeScript` | Collected |

The quarterly pipeline has produced **255 validated snapshots** across these repositories. The advanced depth feature was recomputed within each snapshot, and all 255 snapshots passed the depth-validity check in the exported dataset.

The current SZZ export contains **4,446 candidate records** and **2,392 distinct candidate bug-introducing commit hashes** across three repositories:

| Repository | SZZ candidate records |
|---|---:|
| Mockito | 149 |
| Requests | 24 |
| scikit-learn | 4,273 |
| TypeScript | No records in the current export |

TypeScript is present in the graph dataset, but its SZZ coverage remains unresolved. It must not be interpreted as a repository with no defects, and it should not be included in SZZ-based comparisons until the missing result is explained.

## Technology and implementation

- **Java 25 and Spring Boot** — application and REST API
- **JGit** — repository history, commit DAG construction, and line-level blame
- **PostgreSQL** — repository entities, graph data, snapshots, and extracted features
- **SQL** — quarterly snapshot construction, feature extraction, validation, and export
- **Gradle** — build and dependency management

## Main code and analysis locations

| Path | Purpose |
|---|---|
| `src/main/.../entity` | PostgreSQL entity model |
| `src/main/.../service/CommitDagBuilder.java` | Builds the commit DAG from the cloned repository |
| `src/main/.../service/CommitGraphMetricsCalculator.java` | Calculates commit-level graph metrics and cutoff subgraphs |
| `src/main/.../service/SzzAnalysisService.java` | Coordinates SZZ analysis |
| `src/main/.../service/SzzLineBlamer.java` | Traces changed lines to earlier commits |
| `sql/run/build_quarterly_dag_snapshots.sql` | Builds quarterly commit and edge snapshots |
| `sql/run/extract_quarterly_dag_features.sql` | Extracts quarterly structural and activity features |
| `sql/run/extract_quarterly_dag_advanced_features.sql` | Extracts depth and additional timing features |
| `sql/run/prepare_dag_clustering_features.sql` | Prepares standardized features for clustering |
| `sql/get/` | Snapshot checks, feature checks, validation, and exports |
| `scripts/` | Ingestion and CSV export scripts |

## Methodological documentation

- [Data provenance and timestamp semantics](docs/DATA_PROVENANCE.md)
- [Graph provenance](docs/GRAPH_PROVENANCE.md)
- [Graph metric scope and historical cutoffs](docs/GRAPH_METRIC_SCOPE.md)
- [SZZ procedure and limitations](docs/SZZ.md)
- [Pull request CSV export](docs/CSV_EXPORT.md)
