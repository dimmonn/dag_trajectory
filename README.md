# Repository-grounded PhD walkthrough

## What the research actually is

The PhD is about **whether the structure of a Git commit history is associated with software quality as a project evolves**.

A Git history is not a simple sequence of commits. Each commit points to one or more parents, so the history forms a directed acyclic graph. Branching creates divergent paths; merging reconnects them. Prior work has shown that commit-graph topology contains information about how distributed development is organised, and branching strategies and merge conflicts have separately been associated with software-quality outcomes. The useful research space here is therefore not “Git has branches,” but whether **measurable properties of the evolving commit DAG provide information about later defect-related outcomes after accounting for ordinary project growth and activity**. citeturn943081search0turn587377search4turn769503search2

This distinction matters. SZZ is not the subject of the PhD. It is one instrument used to construct a defect-related outcome. Likewise, the Java application is not the research contribution; it is the data-collection and measurement implementation.

A concise formulation is:

> **Exposure:** structure of a repository's commit DAG at a particular point in its history.  
> **Outcome:** later defect-related evidence derived from bug reports, fixing changes and SZZ.  
> **Study design:** longitudinal comparison of graph structure and subsequent quality indicators.

The study is observational. An association between graph structure and later defects must not be described as evidence that the graph structure caused those defects.

## What the repository actually implements

The repository already contains most of the measurement infrastructure needed for that study. The important sequence is not “mine → run SZZ”; it is **mine → reconstruct the commit DAG → measure the DAG → repeat the measurement historically → construct defect indicators → align the two in time**.

| Stage | What the repository does | Research role |
|---|---|---|
| GitHub mining | Stores commits, parent relations, issues, labels, pull requests, releases and cross-links. `CommitEntity` preserves author and committer times; `PullRequestEntity` supplies PR creation and merge times. | Source data |
| Graph construction | Constructs the commit DAG associated with the captured upstream/default-branch history and records graph provenance including branch, head SHA and analysis time. See `docs/DATA_PROVENANCE.md` and `docs/GRAPH_PROVENANCE.md`. | Defines the object being studied |
| Commit/DAG measurement | Calculates structural properties from parent/child relations and graph position. | Complexity measurements |
| Historical snapshots | Creates cumulative quarterly subgraphs and recalculates graph measurements inside each snapshot rather than reusing measurements from the final graph. See `docs/GRAPH_METRIC_SCOPE.md`, `sql/run/extract_quarterly_dag_advanced_features.sql` and `sql/get/validate_quarterly_dag_snapshots.sql`. | Longitudinal exposure |
| Timing measurements | Calculates timing associated with branching, merging and pull requests. | Development-process context |
| SZZ | Uses bug-labelled issues, merged PRs, fixing commits, JGit diffs and blame to obtain candidate bug-introducing commits. See `docs/SZZ.md`. | Quality measurement instrument |
| Clustering preparation | Prepares standardized quarterly graph features. | Exploratory topology-pattern analysis; clustering itself is not yet a result |
| Analysis dataset | The quarterly graph data can be combined with time-aligned defect indicators. | Remaining empirical study |

The historical recalculation is an important part of the implementation. A depth or descendant-related value computed on the final graph can depend on commits that did not yet exist at an earlier observation date. Recomputing graph properties from snapshot-local edges avoids that particular form of future-information leakage. The need to handle branches and merges explicitly rather than silently linearising Git history is also supported by MSR research: different branch-handling methods produce different histories, and commit DAGs contain structure lost by simple sequential representations. citeturn701971search2turn701971search9

### What the current measurements mean

The README should name measurements by what they calculate rather than by terms such as “parallel activity” or “time to merge.”

**Graph size** is the number of commits and edges present in the snapshot. These are primarily scale variables rather than evidence of complexity by themselves.

**Commit depth** records how far commits lie through the history according to the graph-depth calculation. The quarterly SQL now recomputes this using the edges present in that historical snapshot (`sql/run/extract_quarterly_dag_advanced_features.sql`). Depth distributions therefore describe the shape of that snapshot rather than the final repository.

**Parent count** describes how many earlier commits a commit directly joins. A normal commit normally has one parent; a conventional merge commit has two. This directly identifies merging structure.

**Child count** describes how many later commits directly use a commit as a parent. More than one child represents a point at which history splits into different development paths.

**Branch-point timestamp spread** is calculated only at such a split: it is the difference between the timestamps of the earliest and latest direct child commits. In plain language, it records **how far apart in time the different children of the same commit were created**. It should not be called “time between parallel commits.”

**Second-parent timestamp lag** is calculated for merges: **merge-commit timestamp minus the timestamp of its second parent**. The second parent conventionally represents the tip of the history being merged. The measure therefore tells us how old that tip was at the merge commit's timestamp. It does **not** tell us how long the branch existed, and it should not be labelled “time to merge.”

**Pull-request duration** is much simpler: **merged timestamp minus PR creation timestamp**. It measures elapsed time from opening the PR until merging.

The SQL also records merge counts and distributional observations around these quantities. These measurements should remain separate conceptually. Structural DAG measurements describe the shape of history; PR duration describes the collaboration process around that history.

Commit timestamps themselves require validation. Empirical work has shown that Git author and committer timestamps can contain anomalies and can diverge because of operations such as rebasing and cherry-picking. The repository's preservation of both values is therefore useful; the empirical study should explicitly document which clock is used for each construct and run timestamp-quality checks. citeturn164922search0turn164922search3

## What is already empirically verified

The present exported dataset is sufficient to say that the pipeline works on real repositories, but it is **not yet sufficient to claim the PhD result**.

The verified graph sample contains four repositories: Mockito, Requests, TypeScript and scikit-learn. Together they contain **255 quarterly snapshots**. The snapshot validation queries returned no violations, and all 255 advanced-feature records report snapshot-recomputed valid depth.

The SZZ export contains **4,446 persisted rows**, covering **2,392 distinct candidate bug-introducing commit hashes across three repositories**. Those two numbers must not be treated as interchangeable. A persisted SZZ row represents an issue/fixing-commit/BIC/file relationship, so one candidate BIC can generate multiple rows.

TypeScript currently has **no persisted SZZ output**, despite having substantial bug-labelled issue, PR and commit-link input. That means its SZZ status is unresolved. It does **not** mean that TypeScript has zero defects or zero bug-introducing commits.

That caution is important beyond TypeScript. SZZ begins with a fixing change and blames lines modified by the fix to earlier changes. The original SZZ paper introduced this basic backwards-tracing idea; later evaluations have demonstrated substantial false positives, tangled-change problems and “ghost commits” that ordinary line-based SZZ cannot recover. Candidate BICs must therefore be described as **SZZ-derived candidates**, not ground truth. citeturn587377search0turn769503search5turn769503search7turn769503search10

The implementation in `docs/SZZ.md` is relatively conservative in some useful ways: it starts from explicitly BUG-labelled issues, follows issue-to-PR and PR-to-commit links, restricts processing to merged PRs, processes single-parent fixing commits, and rejects blamed commits whose committer timestamp is later than the issue creation time. It still inherits the fundamental limitations of line-based SZZ: unrelated edits within a fixing commit, addition-only fixes, refactorings, comments/formatting and fixes that modify different files from those that introduced the defect can all affect ascertainment. Those limitations are well documented in the SZZ literature. citeturn769503search4turn235233search5

## Methodological problems that must be handled before modelling

### Retrospective default-branch reachability

This is the most important graph issue left to audit.

The quarterly pipeline currently starts from the commits contained in a captured graph and creates historical observations using a time cutoff. That is better than calculating historical metrics on the final graph, but **timestamp filtering alone is not necessarily equivalent to reconstructing what was reachable from the default branch at that historical date**.

Consider a feature branch containing commits dated January and February that is merged into `main` in May. When examining a March snapshot retrospectively, those January and February commits have old timestamps, but they were not yet reachable from `main` in March. If the snapshot includes them simply because their commit timestamps precede March, information from a later integration event has leaked backwards.

The required validation is concrete: every quarterly snapshot should be rooted at a **historical cutoff head**, and every commit in that snapshot should be an ancestor of that head. The current default-branch first-parent history can provide a practical reconstruction of cutoff heads for the surviving current history. This will not recover commits that disappeared through historical force-pushes or rewriting, so that limitation must remain explicit. Research on distributed repositories confirms that the development history visible through one official repository can differ materially from broader development history, while branch-aware mining itself changes the histories recovered by MSR analyses. citeturn701971search6turn701971search2

### Cumulative growth and size confounding

Many graph measurements mechanically increase as a repository grows. A repository with 30,000 commits has more opportunity to have greater depth, more merges and more branch points than a repository with 5,000 commits. Defects and bug reports also tend to have more opportunities to occur when more development is taking place.

A simple correlation such as

`graph depth → SZZ count`

would therefore be weak evidence. It may merely recover

`more development → larger graph and more defects`.

Change size, churn, history and diffusion are established predictors in defect studies, and JIT quality research routinely incorporates such activity variables. citeturn799284search8

The analysis should therefore contain both **raw structural values** and **scale-aware values**. Appropriate examples for this dataset are merge commits per new commit, branch points per new commit, candidate BICs per new commit, median/p90 timing measurements rather than their sums, quarterly changes in structural measurements, and explicit controls for commit volume and project age.

This is especially important for clustering. Clustering the existing standardized cumulative values may simply create “small/early”, “medium” and “large/late” groups. A topology cluster is useful only if it is not merely a disguised measure of repository size or time.

### SZZ ascertainment

The probability of receiving an SZZ label depends on more than whether a defect existed. A defect must be represented by a suitable bug issue, linked to a PR, the PR must be merged, usable fixing commits must be identified, and the diff/blame operation must produce eligible blamed lines.

That pipeline needs to become explicit data.

For every repository-quarter, retain counts for:

`BUG issue → linked PR → merged PR → linked fixing commit → SZZ-eligible fixing commit → SZZ result`.

TypeScript currently demonstrates why this matters. A project can have a large bug-report population yet have no persisted final SZZ rows for reasons unrelated to true defect incidence.

### Right censoring

A recent commit that appears “clean” may simply not have had enough time for its defect to be discovered, reported and fixed. Software-defect research calls this verification latency. Studies have observed that defect labels can arrive months or years after the inducing change, and evaluations that ignore chronology can produce misleading results. citeturn235233search0turn235233search2

The final quarters therefore cannot be treated in exactly the same way as old quarters. The study needs a fixed observation horizon or a sensitivity analysis using several horizons. For example, a BIC outcome could be considered mature only when at least 12 months of subsequent issue/fix history are available. Six-, twelve- and eighteen-month horizons can then test whether conclusions depend on that choice.

### Temporal alignment

The clean longitudinal unit is:

`graph at quarter t → defects introduced during a defined future window`.

The outcome should not be “all SZZ rows known by quarter t,” because those rows are partly determined by later bug discovery and fixes.

A straightforward primary outcome is:

**number of distinct candidate BIC commits occurring in quarter t+1 / number of commits occurring in quarter t+1.**

A secondary outcome can use distinct bug issues linked through SZZ rather than candidate commits. Raw SZZ row count should remain diagnostic because the row count multiplies across files, fixes and issues.

This preserves the direction of time: DAG state first, subsequent defect-related outcome second.

## Concrete empirical work remaining

The remaining work can be stated as executable research tasks rather than broad dissertation language.

| Action | Input | Output | Validation criterion |
|---|---|---|---|
| Resolve TypeScript SZZ | TypeScript project, local clone, `/szz` endpoint, application log | Successful SZZ output or documented failure reason | Determine whether execution fails, succeeds with zero candidates, or loses candidates at a specific eligibility stage |
| Audit historical reachability | Current default-branch DAG, first-parent chain, quarterly cutoff dates | `cutoff_head_sha` and ancestor set for every quarter | No snapshot commit may fall outside the ancestors of its cutoff head |
| Compare snapshot constructions | Current cumulative timestamp snapshots vs reachability-corrected snapshots | Per-feature differences by repository-quarter | Quantify how many commits and metric values change; report as a sensitivity result |
| Validate timestamps | `author_at`, `committed_at`, graph edges | anomaly table | Count parent-after-child timestamps, extreme dates and author/committer differences; document exclusions |
| Build activity variables | commits and edges by quarter | new commits, new merges, branch points and repository age | Every cumulative count reconciles with quarter increments |
| Build SZZ ascertainment table | bugs, PR links, merge states, commit links, SZZ output | eligibility funnel per repository-quarter | Every loss between stages is counted; TypeScript can be located in the funnel |
| Build outcome table | candidate BIC hashes plus commit dates | distinct BIC count/rate by quarter | Deduplicate hashes; do not substitute SZZ row count for BIC count |
| Apply censoring policy | study end date and candidate BIC/fix dates | mature analysis quarters | Every analysed outcome quarter has the chosen future observation window |
| Construct lagged panel | quarterly graph features and mature SZZ outcomes | one row per project-quarter | Feature quarter precedes outcome quarter; no future feature enters earlier observations |
| Deconfound size | graph features plus activity variables | raw and scale-adjusted feature matrices | Correlation with commit count is inspected before modelling |
| Finish clustering analysis | standardized, scale-aware quarterly graph features | exploratory graph-state clusters | Report silhouette/stability and project/time composition; reject interpretation if clusters only reproduce size/project identity |
| Fit longitudinal models | lagged project-quarter panel | effect estimates with uncertainty | Include project effects, activity/size controls, time trend and overdispersion where needed |
| Run robustness checks | alternative snapshots, clocks, horizons and outcomes | comparison table | Main direction and practical magnitude are reported across specifications |

The final statistical model should match the outcome. A count of candidate BIC commits is naturally a count outcome; if its variance substantially exceeds its mean, a negative-binomial specification is preferable to naïve linear regression. Using the number of commits in the outcome quarter as an offset gives an incidence-rate interpretation. With only **four repositories**, however, strong population-level inference is not justified. Four repositories can support a detailed longitudinal multi-case study, but a claim about software projects generally requires a materially larger repository sample.

The model should therefore start with something close to:

`BIC_count_(project,t+1) ~ DAG_features_(project,t) + development_activity_(project,t) + project + time`

with

`offset = log(commits_(project,t+1))`.

Autocorrelation, lag length and alternative future windows should then be checked rather than automatically adding more predictors.

Clustering should be completed **before being described as a result but not necessarily before regression**. It has a different purpose: finding recurring graph states. Regression tests whether specific graph properties are associated with later outcomes. Neither result should be used as proof of causality.

## Where the actual PhD contribution can be

The novelty is **not** “using a graph for Git.” Commit-DAG topology has already been explicitly studied. Biazzini, Monperrus and Baudry classified topologically important commits and showed recurring structural patterns in Git histories in 2014. A 2026 study has also examined large-scale topology of public software-development history using Software Heritage. citeturn943081search0turn701971search1

The novelty is also **not** “branches affect quality.” Shihab, Bird and Zimmermann studied branching strategy and software quality, and later work has investigated merge conflicts and defect risk. citeturn587377search4turn769503search2

The defensible contribution is narrower and more interesting:

**Treat the native commit DAG as a longitudinal measurable property of the development process, reconstruct its structure at repeated historical points, and test whether changes in that structure carry information about subsequent defect-related outcomes beyond repository size and ordinary development activity.**

That differs from work focused on branch names, one branching strategy, individual merge conflicts, file-level histories or static final-repository topology. Existing research already establishes that topology carries development-process information and that branching/merging can matter for quality; your study can connect those lines through a **time-resolved DAG-to-quality design**. citeturn943081search6turn701971search2turn587377search4turn769503search2

That should still be presented as a **novelty claim to be validated by the dissertation's systematic literature review**, not as an established “first.” The literature found here contains adjacent work, and the strongest thesis will distinguish itself by its measurement design rather than by an unsupported priority claim.

Construct validity will be central. “DAG complexity” cannot mean every number computed from a DAG. Each selected feature needs a stated interpretation: branching intensity, merging intensity, historical depth, persistence/timing of divergence, or integration timing. Likewise, “software quality” in the main analysis means a specific **SZZ-derived defect-related indicator**, not software quality in every possible sense. The limitations of SZZ are sufficiently large that terminology must remain precise. citeturn769503search6turn235233search5

# README-ready research description

## Research workflow

This project studies how the structure of a Git commit history changes over time and whether those changes are associated with later defect-related activity.

**Repository mining.** Commits, parent relationships, issues, pull requests, labels, releases and their links are collected from GitHub. Author and committer timestamps are stored separately.

**Commit graph construction.** Commits reachable from the repository's upstream history form a directed acyclic graph. Each commit is a node and each parent relationship is an edge.

**Graph measurement.** The graph is measured using properties such as commit depth, branching points, merge commits and the number of parent and child relationships. Timing measurements describe the time spread between children of the same branching commit, the timestamp difference between a merge and its second parent, and the time from opening a pull request to merging it.

**Historical measurement.** Each repository is reconstructed at quarterly points in its history. Graph measurements are recalculated inside every historical snapshot so that later commits do not affect earlier graph metrics.

**Defect measurement.** Bug-labelled issues are linked to merged pull requests and fixing commits. SZZ traces changed lines from fixing commits back to earlier commits that may have introduced the defect. These commits are treated as candidate bug-introducing commits, not confirmed causes.

**Longitudinal analysis.** Graph measurements from one quarter are aligned with defect-related indicators from later quarters. Repository size, development activity, time and incomplete recent defect histories are controlled so that simple project growth is not mistaken for graph complexity.

**Exploratory graph states.** Standardized quarterly graph features are prepared for clustering to determine whether recurring commit-DAG structures exist. Feature preparation is implemented; clustering results have not yet been established.

The current verified dataset contains **four repositories and 255 validated quarterly graph snapshots**. The current SZZ export contains **4,446 rows representing 2,392 distinct candidate bug-introducing commit hashes across three repositories**. TypeScript SZZ coverage remains unresolved and is not interpreted as zero defects.

The remaining work is to correct and validate historical default-branch reachability, resolve TypeScript SZZ, build the time-aligned project-quarter dataset, handle repository size and SZZ censoring, complete exploratory clustering, and perform the longitudinal statistical analysis. memcite
