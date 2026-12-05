# Commit DAG Complexity and Software Quality

This project supports PhD research into the relationship between **commit directed acyclic graph (DAG) complexity** and **software quality**. It mines software repositories, reconstructs their commit histories as graphs, measures graph structure over time, derives defect-related indicators, and prepares data for empirical analysis.

## Research and processing pipeline

### 1. Mine repository data

GitHub repository data is collected and persisted in PostgreSQL using the Java/Spring Boot entity model. The model covers:

- Projects and captured project graphs
- Commits and commit-parent relationships
- Issues and issue labels
- Pull requests and issue/PR/commit links
- Releases
- Commit comments and CI/CD metadata

Graph captures retain provenance, including the default branch, captured head SHA, and analysis timestamp. Author and committer timestamps are stored separately.

### 2. Construct the commit DAG

For each repository, commits are represented as nodes and parent-to-child relationships as directed edges. The resulting graph is a DAG representing the repository's commit history. The original captured graph is retained as the source graph.

### 3. Measure DAG structure and complexity

The project extracts structural metrics, including:

- Graph size: commits and edges
- Roots and leaves
- Parent and child counts
- Branch points and merge commits
- Branch-point and merge rates
- Edges per commit
- Graph depth and depth distribution

Additional temporal and integration measures include direct-child time spread at branch points, second-parent timestamp lag, and pull-request cycle time. These measures describe different aspects of graph structure and development activity; they should not all be interpreted as interchangeable measures of complexity.

### 4. Reconstruct historical quarterly DAG snapshots

To study graph evolution, the source DAG is reconstructed at quarterly UTC cutoffs. A snapshot contains only commits before its exclusive cutoff and only edges whose endpoints are both present in that snapshot.

Structural metrics are calculated from each snapshot rather than copied from the full captured graph. In particular, graph depth is recomputed within every snapshot to avoid using information from commits that occurred after the historical observation.

### 5. Derive defect-related quality indicators with SZZ

The application implements line-level SZZ using JGit:

1. Select issues carrying a `BUG` label.
2. Follow links to merged pull requests and their fixing commits.
3. For eligible single-parent fixing commits, identify deleted or replaced lines.
4. Use Git blame to trace those lines to candidate bug-introducing commits.
5. Apply the issue-report timestamp filter and persist the candidate attributions.

The resulting records are **candidate bug-introducing commits**, not verified defects or ground truth. SZZ is used as an instrument for deriving defect-related quality indicators; it is not the central research topic.

### 6. Build the repository-quarter analysis dataset

Quarterly DAG features are combined with SZZ-derived outcomes at repository-quarter level. The analysis uses the timestamp of the candidate bug-introducing commit to assign SZZ records to a quarter.

DAG predictors are lagged by one quarter when examining subsequent quality outcomes. This provides temporal ordering and helps avoid using future graph information to explain earlier outcomes.

### 7. Perform empirical analysis

The analysis examines the relationship between DAG complexity and defect-related quality indicators using:

- Descriptive statistics and distributions
- Correlation analysis
- Count regression (Poisson and negative binomial)
- Repository fixed effects and time controls
- Alternative metrics and robustness checks

The purpose is to investigate whether and how structural characteristics of commit history are associated with software quality over project evolution. The observational design does not, by itself, establish causality.

## Current research status

The current exported dataset contains four repository graphs:

- `mockito/mockito`
- `psf/requests`
- `scikit-learn/scikit-learn`
- `microsoft/TypeScript`

Quarterly DAG snapshots and advanced features have been generated and validated for all four repositories: **255 snapshots in total**.

The current SZZ export contains **4,446 records** and **2,392 distinct candidate bug-introducing commits** across three repositories:

| Repository | SZZ records |
|---|---:|
| Mockito | 149 |
| Requests | 24 |
| scikit-learn | 4,273 |
| TypeScript | Not included in the current SZZ results |

TypeScript is present in the graph dataset, but its SZZ processing was not confirmed complete. It is therefore excluded from the current SZZ-based analysis rather than treated as having zero defects.

The initial repository-quarter panel contains **206 observations** across Mockito, Requests, and scikit-learn. The exploratory analysis includes **203 observations with previous-quarter DAG predictors**.

## Remaining research work

- Extend the repository sample and confirm complete quality-indicator coverage.
- Validate and select a focused set of DAG complexity measures.
- Assess complementary quality indicators and SZZ sensitivity.
- Account for repository size, development activity, project age, and other potential confounders.
- Perform robustness and sensitivity analyses across metrics, time lags, and model specifications.
- Interpret the results and evaluate their generalizability.

## Repository implementation

The implementation uses Java, Spring Boot, JGit, and PostgreSQL. SQL scripts under `sql/run` build quarterly snapshots and extract graph features; validation and export scripts are under `sql/get`, `sql/export`, and `scripts`.

Further technical details:

- [Data provenance](docs/DATA_PROVENANCE.md)
- [Graph provenance](docs/GRAPH_PROVENANCE.md)
- [Graph metric scope](docs/GRAPH_METRIC_SCOPE.md)
- [SZZ procedure and limitations](docs/SZZ.md)
- [CSV export](docs/CSV_EXPORT.md)
