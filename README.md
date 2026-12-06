# Commit DAG Complexity and Software Quality

This project studies the relationship between the structure of a software project's commit history and software quality.

## Workflow

1. **Collect repository data** - retrieve commits, commit relationships, issues, labels, pull requests, releases, comments, and CI/CD data from GitHub.
2. **Build commit graphs** - represent each commit as a node and each parent-child relationship as an edge.
3. **Measure graph complexity** - calculate the number of commits, graph connections, starting and ending commits, branches, merges, and the longest chain of commits.
4. **Measure development and merge timing** - calculate how much time passes between the first and last child commits of a branching commit; the timestamp difference between a merge commit and the second commit it joins; and the time from opening a pull request to merging it.
5. **Track graph changes over time** - create quarterly snapshots using only commits that existed by each quarter's cutoff, and calculate the graph measurements for each snapshot.
6. **Identify potential bug-introducing commits** - use SZZ to trace bug fixes back to earlier commits that may have introduced the bugs.
7. **Study the relationship** - compare graph measurements from one quarter with bug-related indicators in later quarters.

## Implementation

The Spring Boot application collects GitHub data and stores it in PostgreSQL using a relational entity model. Each graph capture records the default branch, captured head commit, and capture time.

The commit graph is a directed acyclic graph (DAG): each commit is a node, and each parent-to-child relationship is an edge.

Quarterly snapshots are reconstructed from the source graph. Only commits before the quarter's cutoff are included. Metrics are recalculated within each snapshot so that later commits do not affect earlier measurements.

SZZ uses issue labels, merged pull requests, fixing commits, and JGit blame to identify candidate bug-introducing commits. These are potential sources of bugs, not confirmed defects. SZZ is used to derive defect-related indicators; it is not the main research topic.

## Current dataset

Four repositories have been collected:

- `mockito/mockito`
- `psf/requests`
- `scikit-learn/scikit-learn`
- `microsoft/TypeScript`

The quarterly graph dataset contains **255 validated snapshots** across the four repositories.

The current SZZ export contains **4,446 candidate records** and **2,392 distinct candidate bug-introducing commits** across three repositories:

| Repository | Candidate records |
|---|---:|
| Mockito | 149 |
| Requests | 24 |
| scikit-learn | 4,273 |
| TypeScript | Not included in the current SZZ results |

TypeScript is included in the graph dataset, but its SZZ result is still under investigation. The absence of SZZ records is not interpreted as an absence of bugs.

## Technology

- Java and Spring Boot
- JGit for Git history and line-level blame
- PostgreSQL for repository data and analysis results
- SQL scripts for quarterly snapshots, feature extraction, validation, and export

## Further documentation

- [Data provenance](docs/DATA_PROVENANCE.md)
- [Graph provenance](docs/GRAPH_PROVENANCE.md)
- [Graph metric scope](docs/GRAPH_METRIC_SCOPE.md)
- [SZZ procedure and limitations](docs/SZZ.md)
- [CSV export](docs/CSV_EXPORT.md)
