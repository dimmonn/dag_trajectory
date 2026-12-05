# Commit DAG Complexity and Software Quality

This project investigates whether the structure of a software project's commit history is related to software quality.

The workflow is:

1. Collect repository data from GitHub.
2. Build a graph of the repository's commit history.
3. Measure the structure of that graph.
4. Repeat the measurements for historical quarterly snapshots.
5. Use SZZ to identify commits that may have introduced bugs.
6. Compare graph measurements with defect-related data over time.

## What the application does

### 1. Collect repository data

The Spring Boot application collects GitHub data and stores it in PostgreSQL. The database model includes projects, commits, commit relationships, issues and labels, pull requests, releases, comments, and CI/CD information.

For each graph capture, we store the repository's default branch, the captured head commit, and the capture time.

### 2. Build the commit graph

Each commit is a node. Each connection from a parent commit to its child is an edge.

Together, these nodes and edges form a directed acyclic graph (DAG) of the repository's development history.

### 3. Measure the graph

We calculate measurements that describe the size and shape of the commit graph, including:

- Number of commits and connections
- Number of starting and ending commits
- Number of branches and merges
- Number of parents and children per commit
- Graph depth: the longest chain of commits

We also measure timing around development and integration:

- **Time between parallel commits:** how far apart in time the direct child commits of the same commit were made.
- **Time to merge:** the time between a merge commit and the commit brought into the main history.
- **Pull request duration:** the time from opening a pull request to merging it.

These measurements help describe how work is split across branches and brought back together.

### 4. Build quarterly snapshots

We reconstruct the commit graph at quarterly points in time. Each snapshot contains only commits that existed before that quarter's cutoff.

We calculate the graph measurements again for every snapshot. This is important: using measurements from the complete graph could include commits that had not happened yet at the historical point being studied.

### 5. Identify possible bug-introducing commits

We use a line-level SZZ implementation based on JGit.

It starts with issues labelled as bugs, follows their links to merged pull requests and fixing commits, and uses Git blame to trace changed lines back to earlier commits.

The result is a list of **candidate bug-introducing commits**. These are possible sources of bugs, not confirmed defects. SZZ provides defect-related indicators for the research; it is not the main research topic.

### 6. Prepare the data for analysis

We combine quarterly graph measurements with SZZ results by repository and quarter. This lets us examine whether graph structure in one quarter is associated with bug-related outcomes in a later quarter.

## Current dataset

The current dataset contains four repositories:

- `mockito/mockito`
- `psf/requests`
- `scikit-learn/scikit-learn`
- `microsoft/TypeScript`

We generated and validated **255 quarterly graph snapshots** across these repositories.

The current SZZ export contains **4,446 candidate records**, representing **2,392 distinct candidate bug-introducing commits** across three repositories:

| Repository | Candidate records |
|---|---:|
| Mockito | 149 |
| Requests | 24 |
| scikit-learn | 4,273 |
| TypeScript | No SZZ records in the current export |

TypeScript is included in the graph dataset, but its SZZ result is still being investigated. The absence of SZZ records must not be interpreted as evidence that the project had no bugs.

## Technology

- Java and Spring Boot
- JGit for Git history and line-level blame
- PostgreSQL for storing repository data and analysis results
- SQL scripts for quarterly snapshots, feature extraction, validation, and export

## Further documentation

- [Data provenance](docs/DATA_PROVENANCE.md)
- [Graph provenance](docs/GRAPH_PROVENANCE.md)
- [Graph metric scope](docs/GRAPH_METRIC_SCOPE.md)
- [SZZ procedure and limitations](docs/SZZ.md)
- [CSV export](docs/CSV_EXPORT.md)
