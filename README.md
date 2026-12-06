# Repository mining and data model

- We collect data for each GitHub repository via the API (commits, branches, releases, issues, pull requests, etc.). These are stored in Java entity classes (in `com.uj.graph.dag_trajectory.entity`): for example, **Repository** (project info, default branch), **Commit** (SHA, author, timestamp, parent SHAs), **Branch**, **Release**, **Issue**, **PullRequest**, and association tables linking commits to branches or repositories.  
- The entity classes mirror database tables (via Spring Data JPA). For instance, each `Commit` object has fields for its SHA, author, timestamp, and pointers to its parent commits. A root commit has no parents, a normal commit has one parent, and a merge commit has multiple parents. This forms a Git **commit graph**: each new commit creates directed edges back to its parent(s).

# Commit DAG construction

- The **CommitDagBuilder** service builds the full commit graph for a repo’s default branch. It loads all commits reachable from the branch head, then links each commit node to its parent nodes, creating a directed acyclic graph (no cycles, as new commits only point to older ones).  
- This graph is built on the in-memory JGraphT structure (or similar), so we can traverse and measure it. We assume the default branch never changes historically (we need to confirm this later as a limitation).

# Graph metrics computation

- Once the commit DAG is built, we run **CommitGraphMetricsCalculator** (and related services) to extract structural features. These include:  
  - **Commit count:** total nodes in the DAG.  
  - **Depth:** length of the longest path from a root (initial commit) to any leaf (current head).  
  - **Branches:** number of commits with more than one child (i.e. branching points).  
  - **Merges:** number of commits with more than one parent (i.e. merge commits).  
  - **Ancestors/Descendants:** counts or average lengths (though some may be redundant with depth).  
  - **Branch depth:** for each branching commit, the max distance to its leaf descendants.  
  - **Child timestamp spread:** for a commit with multiple direct children, the time difference between the earliest child and the latest child. (Implemented as **latest_child_time – earliest_child_time**; *not* a full branch lifetime.)  
  - **Merge parent lag:** for a merge commit with two parents, the difference **(merge_time – second_parent_time)**. This is simply a timestamp difference, not a true “time to merge”.  
  - **Pull request duration:** the time **(merge_time – PR_open_time)** for pull requests that were merged.  
- All metrics are computed exactly as above (for example, “child timestamp spread” is coded as the range of child commit timestamps). No extra interpretation is assumed. The raw values are stored per repository.

# Quarterly snapshot pipeline

- We create historical snapshots of each project on a quarterly basis. For each calendar quarter (Q1, Q2, …), we “freeze” the data to commits and releases up to that quarter’s end. This is done in SQL scripts under `sql/get/` and `sql/run/`. The basic flow per quarter is:  
  1. **Data extraction (`sql/get/`)**: Query and filter the existing data (the repository tables) to select all commits, issues, PRs, etc. with timestamps ≤ quarter-end. Also capture which branch was the default at that time. This produces a “snapshot” of raw data.  
  2. **Metric computation (`sql/run/`)**: Insert this snapshot into temp tables and run procedures to recompute graph metrics as of that date. For example, SQL might call stored routines or queries to count merges, compute depth, etc. (The Java services are typically run once on the full graph; for snapshots we either re-run the service on a reduced dataset or use SQL equivalents.)  
  3. **Output tables**: The results go into summary tables, e.g. `commit_graph_metrics(repo_id, quarter, commit_count, depth, branches, merges, ...)`. We repeat this for each repository and each quarter up to the latest data.  
- **Validation:** It means that for each quarterly snapshot we assume all commits on the default branch up to that date are included, and we check that each snapshot’s commit graph is connected. However, since we pick commits by their dates alone, some commits from feature branches can slip in early and appear with no parent or child in the snapshot. For example, a commit made on a feature branch on Mar 20 (merged into main on Apr 10) would show up in the Mar snapshot (by date) even though it wasn’t on main yet – so it looks like a “root” (no parent) in that snapshot. (We haven’t yet added a step to double-check the actual main-branch head at each past quarter.)

# Defect labeling (SZZ)

- We identify likely bug-introducing commits using an SZZ implementation (in `com.uj.graph.dag_trajectory.service`). The process is: find all bug-fix commits (e.g. commits referencing bug issues or bug keywords), then for each changed line in those fixes, trace back through Git blame to the commit that last modified that line. Those are marked as candidate defect-introducing commits.  
- The output is a table of “buggy commits” with links to the fixes. We join this back to the repository-quarter snapshots to count how many SZZ bugs appeared in each period. Note: SZZ is run on Java code only. We lack TypeScript SZZ, so projects with TS code have incomplete defect labels (we mark TS defects as missing, not zero).  
- These SZZ results (commits tagged as bug-introducing) become the main software-quality **outcome** for analysis.

# Feature dataset preparation

- We merge the graph metrics and defect data into a final analysis dataset. Each row represents one repository in one quarter. Columns include: all the calculated graph metrics (commit count, depth, merges, etc.), control variables (e.g. total commits, developers count, project age, churn if available), and the outcome (bug count or defect-indicator from SZZ in the following quarter).  
- This merge is done in SQL: join the `commit_graph_metrics` table to a `defects_per_quarter` table and to repository metadata. We output a flat file or database table like `features(repo_id, quarter, commit_count, branches, merges, child_time_spread, merge_lag, PR_duration, bug_count, project_age, dev_count, ...)`.  
- We also generate standardized versions of the graph metrics (z-scores) for potential clustering or regression use.

# Analysis plan

- With the dataset ready, the intended analysis is to test whether DAG-structure metrics predict software quality. In plain terms: does higher branching or merging complexity lead to more bugs later, controlling for size and age?  
- **Feature screening:** First, we will examine correlations among predictors. Metrics like “number of merges” and “number of branches” may be strongly related (both arise from the same commit count), so we will avoid redundancy (e.g. drop one if nearly collinear). We also check if our timestamp-based features overlap with simpler counts.  
- **Clustering (optional):** We may apply clustering to projects based on their graph metrics over time to see if distinct development patterns emerge. This is exploratory; if clusters aren’t clear or meaningful, we won’t force this step.  
- **Statistical modeling:** We will compare at least two models: a **baseline** model with only control variables (commit count, age, dev count, etc.) and a **full** model adding the graph metrics. For example, a linear or logistic regression where the dependent variable is next-quarter bug count or a binary defect indicator. We will evaluate whether adding DAG metrics improves prediction (e.g. via R², AIC).  
- **Validation:** We will do this analysis separately for each repository (cross-project comparison) and possibly in a pooled model with project fixed effects. We will also try an out-of-sample check by training on some quarters/repos and testing on others, if sample size allows.  
- **Sensitivity analysis:** We note limitations (see below). We will check how sensitive results are to choices like the length of the follow-up window (we use one quarter after) and the SZZ assumptions. We will not claim any causal effect of DAG structure on bugs, only report associations with appropriate caveats.

# Limitations and next steps

- **Data coverage:** We currently have processed 4 repositories, covering 255 quarterly snapshots in total, and SZZ results for 3 of them (4446 defect entries). One repo (TypeScript project) lacks SZZ. These are the figures reported; we should verify and report them precisely in the dissertation.  
- **Snapshot accuracy:** The retrospective slicing by timestamp assumes the default branch and commit history as captured in our database matches the real historical state. There could be merged branches or deletions not captured. We mention this as a threat.  
- **Metric relevance:** Some computed metrics (roots, leaves, timestamp spreads) are more diagnostic than predictive. We should clarify in text which are just diagnostics versus intended predictors. For example, by construction a complete history has one leaf (the current head) and one or multiple roots (initial commits). We do not treat “root count” as a complexity measure.  
- **Reporting:** The README itself will link to the relevant Java and SQL code (with class/method names) where these steps are implemented. For example, metrics computation happens in `CommitGraphMetricsCalculator.java` and the SZZ logic in `BugIntroducingCommitFinder.java`.   
- **Final dataset:** The final output of the pipeline will be a prepared dataset (e.g. CSV or database table) ready for analysis. Completing the PhD requires performing the statistical tests above and writing up the findings (these are not done yet).

Overall, the repository contains the data collection and metric-computation pipeline. The README above describes each stage in simple terms (what it does, what it outputs) without unnecessary jargon. The actual code and SQL scripts carry out these operations precisely as summarized.
