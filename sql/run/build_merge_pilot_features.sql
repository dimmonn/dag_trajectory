-- Build a small, reproducible merge-level pilot from the captured DAG.
-- Edit ONLY the parameters below for another project/period.
-- All dates are UTC; end and observed-through are exclusive.
BEGIN;

CREATE TEMP TABLE mp_params ON COMMIT DROP AS
SELECT '944308d2-d6d6-3fd8-89d2-3e4381f6994d'::text AS project_ref,
       TIMESTAMPTZ '2020-01-01 00:00:00+00' AS start_at,
       TIMESTAMPTZ '2022-01-01 00:00:00+00' AS end_at,
       TIMESTAMPTZ '2023-01-01 00:00:00+00' AS observed_through,
       180::integer AS followup_days,
       100::integer AS sample_limit; -- deterministic pilot; increase after validation

CREATE TABLE IF NOT EXISTS merge_pilot_runs (
    project_ref text PRIMARY KEY,
    repository text NOT NULL,
    head_sha text NOT NULL,
    captured_at timestamptz NOT NULL,
    start_at timestamptz NOT NULL,
    end_at timestamptz NOT NULL,
    observed_through timestamptz NOT NULL,
    followup_days integer NOT NULL CHECK (followup_days > 0),
    sample_limit integer NOT NULL CHECK (sample_limit > 0),
    available_merges bigint NOT NULL,
    szz_rows bigint NOT NULL,
    generated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS merge_pilot_features (
    project_ref text NOT NULL REFERENCES merge_pilot_runs(project_ref) ON DELETE CASCADE,
    merge_sha text NOT NULL,
    merge_time timestamptz NOT NULL,
    first_parent text,
    second_parent text,
    parent_count integer NOT NULL,
    merge_base text,
    status text NOT NULL,
    first_only_commits bigint,
    second_only_commits bigint,
    first_nested_merges bigint,
    second_nested_merges bigint,
    base_to_merge_seconds bigint,
    candidate_bic_commits bigint,
    candidate_bug_issues bigint,
    PRIMARY KEY (project_ref, merge_sha)
);

CREATE TABLE IF NOT EXISTS merge_pilot_code_changes (
    project_ref text NOT NULL,
    merge_sha text NOT NULL,
    first_changed_paths bigint NOT NULL CHECK (first_changed_paths >= 0),
    second_changed_paths bigint NOT NULL CHECK (second_changed_paths >= 0),
    overlapping_paths bigint NOT NULL CHECK (overlapping_paths >= 0),
    integrated_changed_paths bigint NOT NULL CHECK (integrated_changed_paths >= 0),
    integrated_additions bigint NOT NULL CHECK (integrated_additions >= 0),
    integrated_deletions bigint NOT NULL CHECK (integrated_deletions >= 0),
    integrated_nontext_paths bigint NOT NULL CHECK (integrated_nontext_paths >= 0),
    PRIMARY KEY (project_ref, merge_sha),
    FOREIGN KEY (project_ref, merge_sha)
        REFERENCES merge_pilot_features(project_ref, merge_sha) ON DELETE CASCADE,
    CHECK (overlapping_paths <= LEAST(first_changed_paths, second_changed_paths)),
    CHECK (integrated_nontext_paths <= integrated_changed_paths)
);

-- Serialize pilot rebuilds against the JGit extractor, which locks the run row.
LOCK TABLE merge_pilot_runs IN SHARE ROW EXCLUSIVE MODE;

-- Read directly from the stored graph JSON to avoid mixing stale source tables
-- with a newer HEAD. Preserve the actual order of Git parents.
CREATE TEMP TABLE mp_capture ON COMMIT DROP AS
SELECT p.*, g.graph_json::jsonb AS graph,
       g.graph_json::jsonb->>'headSha' AS head_sha,
       to_timestamp((g.graph_json::jsonb->>'analyzedAtEpochSecond')::bigint) AS captured_at,
       (g.graph_json::jsonb->>'owner') || '/' || (g.graph_json::jsonb->>'name') AS repository
FROM mp_params p JOIN project_graphs g USING (project_ref)
WHERE g.source_project_ref IS NULL;

DO $$
BEGIN
    IF (SELECT count(*) FROM mp_capture) <> 1 THEN
        RAISE EXCEPTION 'Expected exactly one root graph for project_ref';
    END IF;
    IF EXISTS (SELECT 1 FROM mp_capture WHERE head_sha IS NULL
        OR captured_at IS NULL OR repository IS NULL
        OR start_at >= end_at OR end_at > observed_through
        OR observed_through > captured_at OR followup_days <= 0 OR sample_limit <= 0) THEN
        RAISE EXCEPTION 'Invalid parameters or missing graph provenance';
    END IF;
END $$;

CREATE TEMP TABLE mp_nodes ON COMMIT DROP AS
SELECT n->>'hash' AS sha,
       to_timestamp((n->>'committedAtEpochSecond')::bigint) AS commit_time,
       ARRAY(SELECT value FROM jsonb_array_elements_text(n->'parents')
             WITH ORDINALITY AS a(value, ord) ORDER BY ord) AS parents
FROM mp_capture c CROSS JOIN LATERAL jsonb_array_elements(c.graph->'commits') AS n;
ALTER TABLE mp_nodes ADD PRIMARY KEY (sha);
CREATE TEMP TABLE mp_edges ON COMMIT DROP AS
SELECT n.sha AS child_sha, p.parent_sha
FROM mp_nodes n CROSS JOIN LATERAL unnest(n.parents) AS p(parent_sha);
CREATE INDEX ON mp_edges(child_sha);
CREATE INDEX ON mp_edges(parent_sha);
ANALYZE mp_nodes;
ANALYZE mp_edges;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM mp_nodes WHERE commit_time IS NULL)
       OR EXISTS (SELECT 1 FROM mp_edges e LEFT JOIN mp_nodes n ON n.sha=e.parent_sha WHERE n.sha IS NULL)
       OR NOT EXISTS (SELECT 1 FROM mp_capture c JOIN mp_nodes n ON n.sha=c.head_sha) THEN
        RAISE EXCEPTION 'Graph missing timestamps, parents or captured HEAD; do not infer missing history';
    END IF;
END $$;

CREATE TEMP TABLE mp_szz ON COMMIT DROP AS
SELECT b.bic_commit_hash AS sha, b.issue_number,
       to_timestamp(i.created_at) AS report_time,
       to_timestamp(f.committed_at) AS fix_time
FROM mp_capture c JOIN bug_introducing_commits b USING (project_ref)
LEFT JOIN issues i ON i.project_ref=b.project_ref AND i.issue_number=b.issue_number
LEFT JOIN commits f ON f.project_ref=b.project_ref AND f.commit_hash=b.fix_commit_hash
WHERE b.algorithm='SZZ_LINE_BLAME_V2';
CREATE INDEX ON mp_szz(sha);
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM mp_szz) THEN
        RAISE EXCEPTION 'No persisted SZZ evidence for project; missing is not zero';
    END IF;
    IF EXISTS (SELECT 1 FROM mp_szz WHERE report_time IS NULL OR fix_time IS NULL) THEN
        RAISE EXCEPTION 'Unresolved SZZ issue or fixing commit timestamp';
    END IF;
END $$;

-- First-parent chain of the captured HEAD; not a claim about past branch refs.
CREATE TEMP TABLE mp_population ON COMMIT DROP AS
WITH RECURSIVE chain(sha) AS (
    SELECT head_sha FROM mp_capture
    UNION
    SELECT n.parents[1] FROM chain c JOIN mp_nodes n USING (sha)
    WHERE cardinality(n.parents)>0
)
SELECT n.sha AS merge_sha, n.commit_time AS merge_time,
       n.parents[1] AS first_parent, n.parents[2] AS second_parent,
       cardinality(n.parents) AS parent_count,
       n.commit_time + c.followup_days * INTERVAL '24 hours' AS deadline
FROM chain JOIN mp_nodes n USING (sha) CROSS JOIN mp_capture c
WHERE cardinality(n.parents)>1 AND n.commit_time>=c.start_at AND n.commit_time<c.end_at;

-- Deterministic hash sample of the population before applying exclusion criteria.
CREATE TEMP TABLE mp_sample ON COMMIT DROP AS
SELECT * FROM mp_population ORDER BY md5(merge_sha), merge_sha
LIMIT (SELECT sample_limit FROM mp_capture);
CREATE UNIQUE INDEX ON mp_sample(merge_sha);

-- Compute reachability from both ordered parents, using UNION to deduplicate
-- ancestors reached through multiple paths. This is intentionally a small pilot.
CREATE TEMP TABLE mp_reach ON COMMIT DROP AS
WITH RECURSIVE reach(merge_sha, side, sha) AS (
    SELECT s.merge_sha, v.side, v.sha FROM mp_sample s CROSS JOIN mp_capture c
    CROSS JOIN LATERAL (VALUES (1,s.first_parent),(2,s.second_parent)) v(side,sha)
    WHERE s.parent_count=2 AND s.deadline<=c.observed_through
    UNION
    SELECT r.merge_sha, r.side, e.parent_sha
    FROM reach r JOIN mp_edges e ON e.child_sha=r.sha
)
SELECT * FROM reach;
CREATE UNIQUE INDEX ON mp_reach(merge_sha,side,sha);
ANALYZE mp_reach;

CREATE TEMP TABLE mp_membership ON COMMIT DROP AS
SELECT merge_sha, sha, bool_or(side=1) AS on_first, bool_or(side=2) AS on_second
FROM mp_reach GROUP BY merge_sha,sha;
CREATE UNIQUE INDEX ON mp_membership(merge_sha,sha);
ANALYZE mp_membership;

-- Best common ancestors: common ancestors with no common direct child.
-- A common descendant implies the entire intervening ancestry is common.
CREATE TEMP TABLE mp_bases ON COMMIT DROP AS
SELECT m.merge_sha, count(*) AS base_count, min(m.sha) AS merge_base
FROM mp_membership m
WHERE m.on_first AND m.on_second
  AND NOT EXISTS (
      SELECT 1 FROM mp_edges e JOIN mp_membership child
        ON child.merge_sha=m.merge_sha AND child.sha=e.child_sha
      WHERE e.parent_sha=m.sha AND child.on_first AND child.on_second
  )
GROUP BY m.merge_sha;

CREATE TEMP TABLE mp_counts ON COMMIT DROP AS
SELECT m.merge_sha,
       count(*) FILTER (WHERE on_first AND NOT on_second) AS first_only,
       count(*) FILTER (WHERE on_second AND NOT on_first) AS second_only,
       count(*) FILTER (WHERE on_first AND NOT on_second AND cardinality(n.parents)>1) AS first_nested,
       count(*) FILTER (WHERE on_second AND NOT on_first AND cardinality(n.parents)>1) AS second_nested
FROM mp_membership m JOIN mp_nodes n USING (sha)
GROUP BY m.merge_sha;

CREATE TEMP TABLE mp_eligible ON COMMIT DROP AS
SELECT s.*, CASE WHEN b.base_count=1 THEN b.merge_base END AS merge_base,
       x.first_only, x.second_only, x.first_nested, x.second_nested,
       CASE WHEN b.base_count=1 THEN extract(epoch FROM s.merge_time-n.commit_time)::bigint END AS base_lag,
       CASE WHEN s.parent_count<>2 THEN 'non_two_parent'
            WHEN s.deadline>c.observed_through THEN 'incomplete_followup'
            WHEN coalesce(b.base_count,0)<>1 THEN 'no_unique_base'
            WHEN x.first_only=0 OR x.second_only=0 THEN 'no_divergence'
            WHEN n.commit_time>s.merge_time THEN 'negative_base_lag'
            ELSE 'eligible' END AS status
FROM mp_sample s CROSS JOIN mp_capture c
LEFT JOIN mp_bases b USING (merge_sha)
LEFT JOIN mp_counts x USING (merge_sha)
LEFT JOIN mp_nodes n ON n.sha=b.merge_base;

-- Attribute evidence only to newly reachable commits, plus the merge itself.
-- Require both report and fixing-commit timestamps within the fixed window.
CREATE TEMP TABLE mp_outcomes ON COMMIT DROP AS
WITH introduced AS (
    SELECT m.merge_sha, m.sha FROM mp_membership m
    JOIN mp_eligible e USING (merge_sha)
    WHERE e.status='eligible' AND m.on_second AND NOT m.on_first
    UNION ALL
    SELECT merge_sha, merge_sha FROM mp_eligible WHERE status='eligible'
)
SELECT e.merge_sha, count(DISTINCT b.sha) AS bic_count,
       count(DISTINCT b.issue_number) AS issue_count
FROM mp_eligible e JOIN introduced j USING (merge_sha)
LEFT JOIN mp_szz b ON b.sha=j.sha AND b.report_time>=e.merge_time
                  AND b.fix_time>=b.report_time AND b.fix_time<e.deadline
WHERE e.status='eligible'
GROUP BY e.merge_sha;

-- Replace only the selected project's pilot; code-change rows cascade.
DELETE FROM merge_pilot_runs r USING mp_capture c WHERE r.project_ref=c.project_ref;
INSERT INTO merge_pilot_runs(project_ref,repository,head_sha,captured_at,start_at,end_at,
                            observed_through,followup_days,sample_limit,available_merges,szz_rows)
SELECT project_ref,repository,head_sha,captured_at,start_at,end_at,observed_through,
       followup_days,sample_limit,(SELECT count(*) FROM mp_population),(SELECT count(*) FROM mp_szz)
FROM mp_capture;

INSERT INTO merge_pilot_features(project_ref,merge_sha,merge_time,first_parent,second_parent,
    parent_count,merge_base,status,first_only_commits,second_only_commits,first_nested_merges,
    second_nested_merges,base_to_merge_seconds,candidate_bic_commits,candidate_bug_issues)
SELECT c.project_ref,e.merge_sha,e.merge_time,e.first_parent,e.second_parent,
       e.parent_count,e.merge_base,e.status,e.first_only,e.second_only,e.first_nested,
       e.second_nested,e.base_lag,o.bic_count,o.issue_count
FROM mp_eligible e CROSS JOIN mp_capture c LEFT JOIN mp_outcomes o USING (merge_sha);

SELECT status,count(*) AS merges FROM merge_pilot_features
WHERE project_ref=(SELECT project_ref FROM mp_capture) GROUP BY status ORDER BY status;
COMMIT;
