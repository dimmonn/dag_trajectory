-- Build a reproducible merge-level pilot across all captured root DAGs.
-- Shared UTC date parameters; the sample limit applies separately to each project.
BEGIN;
SET TRANSACTION ISOLATION LEVEL REPEATABLE READ;

CREATE TEMP TABLE mp_params ON COMMIT DROP AS
SELECT TIMESTAMPTZ '2020-01-01 00:00:00+00' AS start_at,
       TIMESTAMPTZ '2022-01-01 00:00:00+00' AS end_at,
       TIMESTAMPTZ '2023-01-01 00:00:00+00' AS observed_through,
       180::integer AS followup_days,
       100::integer AS sample_limit;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM mp_params WHERE start_at>=end_at
        OR end_at>observed_through OR followup_days<=0 OR sample_limit<=0) THEN
        RAISE EXCEPTION 'Invalid pilot parameters';
    END IF;
END $$;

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

-- Record every root project, including those not eligible for labelled analysis.
CREATE TABLE IF NOT EXISTS merge_pilot_project_status (
    project_ref text PRIMARY KEY,
    repository text,
    head_sha text,
    status text NOT NULL,
    szz_rows bigint NOT NULL,
    unresolved_szz_rows bigint NOT NULL,
    generated_at timestamptz NOT NULL DEFAULT now()
);

-- Pilot rebuild and extraction must not run concurrently.
LOCK TABLE merge_pilot_runs IN SHARE ROW EXCLUSIVE MODE;

-- Read directly from the captured JSON, retaining ordered parents.
CREATE TEMP TABLE mp_capture ON COMMIT DROP AS
SELECT g.project_ref,p.*,g.graph_json::jsonb AS graph,
       g.graph_json::jsonb->>'headSha' AS head_sha,
       to_timestamp((g.graph_json::jsonb->>'analyzedAtEpochSecond')::bigint) AS captured_at,
       (g.graph_json::jsonb->>'owner') || '/' || (g.graph_json::jsonb->>'name') AS repository
FROM project_graphs g CROSS JOIN mp_params p
WHERE g.source_project_ref IS NULL;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM mp_capture) THEN
        RAISE EXCEPTION 'No root graphs available';
    END IF;
END $$;

CREATE TEMP TABLE mp_nodes ON COMMIT DROP AS
SELECT c.project_ref,n->>'hash' AS sha,
       to_timestamp((n->>'committedAtEpochSecond')::bigint) AS commit_time,
       CASE WHEN jsonb_typeof(n->'parents')='array' THEN
         ARRAY(SELECT value FROM jsonb_array_elements_text(n->'parents')
               WITH ORDINALITY AS a(value,ord) ORDER BY ord)
       END AS parents
FROM mp_capture c CROSS JOIN LATERAL jsonb_array_elements(
    CASE WHEN jsonb_typeof(c.graph->'commits')='array' THEN c.graph->'commits'
         ELSE '[]'::jsonb END) AS n;
CREATE INDEX ON mp_nodes(project_ref,sha);
CREATE TEMP TABLE mp_edges ON COMMIT DROP AS
SELECT n.project_ref,n.sha AS child_sha,p.parent_sha
FROM mp_nodes n CROSS JOIN LATERAL unnest(n.parents) AS p(parent_sha);
CREATE INDEX ON mp_edges(project_ref,child_sha);
CREATE INDEX ON mp_edges(project_ref,parent_sha);
ANALYZE mp_nodes;
ANALYZE mp_edges;

CREATE TEMP TABLE mp_szz ON COMMIT DROP AS
SELECT b.project_ref,b.bic_commit_hash AS sha,b.issue_number,
       to_timestamp(i.created_at) AS report_time,
       to_timestamp(f.committed_at) AS fix_time
FROM mp_capture c JOIN bug_introducing_commits b USING (project_ref)
LEFT JOIN issues i ON i.project_ref=b.project_ref AND i.issue_number=b.issue_number
LEFT JOIN commits f ON f.project_ref=b.project_ref AND f.commit_hash=b.fix_commit_hash
WHERE b.algorithm='SZZ_LINE_BLAME_V2';
CREATE INDEX ON mp_szz(project_ref,sha);
ANALYZE mp_szz;

CREATE TEMP TABLE mp_status ON COMMIT DROP AS
WITH invalid_nodes AS (
    SELECT project_ref FROM mp_nodes
    GROUP BY project_ref
    HAVING count(*)<>count(DISTINCT sha)
        OR count(*) FILTER (WHERE commit_time IS NULL OR parents IS NULL)>0
), missing_parents AS (
    SELECT DISTINCT e.project_ref FROM mp_edges e
    LEFT JOIN mp_nodes n ON n.project_ref=e.project_ref AND n.sha=e.parent_sha
    WHERE n.sha IS NULL
), evidence AS (
    SELECT project_ref,count(*) AS szz_rows,
           count(*) FILTER (WHERE report_time IS NULL OR fix_time IS NULL) AS unresolved
    FROM mp_szz GROUP BY project_ref
)
SELECT c.project_ref,c.repository,c.head_sha,
       CASE WHEN c.head_sha IS NULL OR c.head_sha !~ '^[0-9a-f]{40}$'
                  OR c.captured_at IS NULL OR c.repository IS NULL THEN 'missing_graph_provenance'
            WHEN c.captured_at<c.observed_through THEN 'capture_before_cutoff'
            WHEN bad.project_ref IS NOT NULL OR missing.project_ref IS NOT NULL
                  OR NOT EXISTS (SELECT 1 FROM mp_nodes n
                      WHERE n.project_ref=c.project_ref AND n.sha=c.head_sha)
                THEN 'invalid_graph'
            WHEN coalesce(s.szz_rows,0)=0 THEN 'missing_szz'
            WHEN s.unresolved>0 THEN 'unresolved_szz'
            ELSE 'ready' END AS status,
       coalesce(s.szz_rows,0) AS szz_rows,
       coalesce(s.unresolved,0) AS unresolved_szz_rows
FROM mp_capture c LEFT JOIN invalid_nodes bad USING (project_ref)
LEFT JOIN missing_parents missing USING (project_ref)
LEFT JOIN evidence s USING (project_ref);

CREATE TEMP TABLE mp_ready ON COMMIT DROP AS
SELECT c.project_ref,c.repository,c.head_sha,c.captured_at,c.start_at,c.end_at,
       c.observed_through,c.followup_days,c.sample_limit,s.szz_rows
FROM mp_capture c JOIN mp_status s USING (project_ref)
WHERE s.status='ready';

-- First-parent chain from each captured HEAD, not historical branch refs.
CREATE TEMP TABLE mp_population ON COMMIT DROP AS
WITH RECURSIVE chain(project_ref,sha) AS (
    SELECT project_ref,head_sha FROM mp_ready
    UNION
    SELECT c.project_ref,n.parents[1] FROM chain c JOIN mp_nodes n USING (project_ref,sha)
    WHERE cardinality(n.parents)>0
)
SELECT n.project_ref,n.sha AS merge_sha,n.commit_time AS merge_time,
       n.parents[1] AS first_parent,n.parents[2] AS second_parent,
       cardinality(n.parents) AS parent_count,
       n.commit_time+c.followup_days*INTERVAL '24 hours' AS deadline
FROM chain JOIN mp_nodes n USING (project_ref,sha)
JOIN mp_ready c USING (project_ref)
WHERE cardinality(n.parents)>1 AND n.commit_time>=c.start_at AND n.commit_time<c.end_at;

-- Deterministic hash sample per project, before eligibility filtering.
CREATE TEMP TABLE mp_sample ON COMMIT DROP AS
SELECT s.project_ref,s.merge_sha,s.merge_time,s.first_parent,s.second_parent,s.parent_count,s.deadline
FROM (
    SELECT p.*,row_number() OVER (PARTITION BY project_ref ORDER BY md5(merge_sha),merge_sha) AS rn
    FROM mp_population p
) s JOIN mp_ready c USING (project_ref)
WHERE s.rn<=c.sample_limit;
CREATE UNIQUE INDEX ON mp_sample(project_ref,merge_sha);

-- UNION deduplicates all paths to the same ancestor within the same project/merge/side.
CREATE TEMP TABLE mp_reach ON COMMIT DROP AS
WITH RECURSIVE reach(project_ref,merge_sha,side,sha) AS (
    SELECT s.project_ref,s.merge_sha,v.side,v.sha
    FROM mp_sample s JOIN mp_ready c USING (project_ref)
    CROSS JOIN LATERAL (VALUES (1,s.first_parent),(2,s.second_parent)) v(side,sha)
    WHERE s.parent_count=2 AND s.deadline<=c.observed_through
    UNION
    SELECT r.project_ref,r.merge_sha,r.side,e.parent_sha
    FROM reach r JOIN mp_edges e ON e.project_ref=r.project_ref AND e.child_sha=r.sha
)
SELECT * FROM reach;
CREATE UNIQUE INDEX ON mp_reach(project_ref,merge_sha,side,sha);
ANALYZE mp_reach;

CREATE TEMP TABLE mp_membership ON COMMIT DROP AS
SELECT project_ref,merge_sha,sha,bool_or(side=1) AS on_first,bool_or(side=2) AS on_second
FROM mp_reach GROUP BY project_ref,merge_sha,sha;
CREATE UNIQUE INDEX ON mp_membership(project_ref,merge_sha,sha);
ANALYZE mp_membership;

-- Best common ancestors have no direct child common to both histories.
CREATE TEMP TABLE mp_bases ON COMMIT DROP AS
SELECT m.project_ref,m.merge_sha,count(*) AS base_count,min(m.sha) AS merge_base
FROM mp_membership m
WHERE m.on_first AND m.on_second
  AND NOT EXISTS (
      SELECT 1 FROM mp_edges e JOIN mp_membership child
        ON child.project_ref=e.project_ref AND child.merge_sha=m.merge_sha AND child.sha=e.child_sha
      WHERE e.project_ref=m.project_ref AND e.parent_sha=m.sha AND child.on_first AND child.on_second
  )
GROUP BY m.project_ref,m.merge_sha;

CREATE TEMP TABLE mp_counts ON COMMIT DROP AS
SELECT m.project_ref,m.merge_sha,
       count(*) FILTER (WHERE on_first AND NOT on_second) AS first_only,
       count(*) FILTER (WHERE on_second AND NOT on_first) AS second_only,
       count(*) FILTER (WHERE on_first AND NOT on_second AND cardinality(n.parents)>1) AS first_nested,
       count(*) FILTER (WHERE on_second AND NOT on_first AND cardinality(n.parents)>1) AS second_nested
FROM mp_membership m JOIN mp_nodes n USING (project_ref,sha)
GROUP BY m.project_ref,m.merge_sha;

CREATE TEMP TABLE mp_eligible ON COMMIT DROP AS
SELECT s.*,CASE WHEN b.base_count=1 THEN b.merge_base END AS merge_base,
       x.first_only,x.second_only,x.first_nested,x.second_nested,
       CASE WHEN b.base_count=1 THEN extract(epoch FROM s.merge_time-n.commit_time)::bigint END AS base_lag,
       CASE WHEN s.parent_count<>2 THEN 'non_two_parent'
            WHEN s.deadline>c.observed_through THEN 'incomplete_followup'
            WHEN coalesce(b.base_count,0)<>1 THEN 'no_unique_base'
            WHEN x.first_only=0 OR x.second_only=0 THEN 'no_divergence'
            WHEN n.commit_time>s.merge_time THEN 'negative_base_lag'
            ELSE 'eligible' END AS status
FROM mp_sample s JOIN mp_ready c USING (project_ref)
LEFT JOIN mp_bases b USING (project_ref,merge_sha)
LEFT JOIN mp_counts x USING (project_ref,merge_sha)
LEFT JOIN mp_nodes n ON n.project_ref=s.project_ref AND n.sha=b.merge_base;

-- Attribute only newly reachable commits plus the merge itself.
CREATE TEMP TABLE mp_outcomes ON COMMIT DROP AS
WITH introduced AS (
    SELECT m.project_ref,m.merge_sha,m.sha FROM mp_membership m
    JOIN mp_eligible e USING (project_ref,merge_sha)
    WHERE e.status='eligible' AND m.on_second AND NOT m.on_first
    UNION ALL
    SELECT project_ref,merge_sha,merge_sha FROM mp_eligible WHERE status='eligible'
)
SELECT e.project_ref,e.merge_sha,count(DISTINCT b.sha) AS bic_count,
       count(DISTINCT b.issue_number) AS issue_count
FROM mp_eligible e JOIN introduced j USING (project_ref,merge_sha)
LEFT JOIN mp_szz b ON b.project_ref=j.project_ref AND b.sha=j.sha
    AND b.report_time>=e.merge_time AND b.fix_time>=b.report_time AND b.fix_time<e.deadline
WHERE e.status='eligible'
GROUP BY e.project_ref,e.merge_sha;

-- Full refresh of derived pilot tables only; previous code-change rows cascade.
DELETE FROM merge_pilot_runs;
DELETE FROM merge_pilot_project_status;
INSERT INTO merge_pilot_project_status(project_ref,repository,head_sha,status,szz_rows,unresolved_szz_rows)
SELECT project_ref,repository,head_sha,status,szz_rows,unresolved_szz_rows FROM mp_status;

INSERT INTO merge_pilot_runs(project_ref,repository,head_sha,captured_at,start_at,end_at,
                            observed_through,followup_days,sample_limit,available_merges,szz_rows)
SELECT c.project_ref,c.repository,c.head_sha,c.captured_at,c.start_at,c.end_at,
       c.observed_through,c.followup_days,c.sample_limit,
       (SELECT count(*) FROM mp_population p WHERE p.project_ref=c.project_ref),c.szz_rows
FROM mp_ready c;

INSERT INTO merge_pilot_features(project_ref,merge_sha,merge_time,first_parent,second_parent,
    parent_count,merge_base,status,first_only_commits,second_only_commits,first_nested_merges,
    second_nested_merges,base_to_merge_seconds,candidate_bic_commits,candidate_bug_issues)
SELECT e.project_ref,e.merge_sha,e.merge_time,e.first_parent,e.second_parent,
       e.parent_count,e.merge_base,e.status,e.first_only,e.second_only,e.first_nested,
       e.second_nested,e.base_lag,o.bic_count,o.issue_count
FROM mp_eligible e LEFT JOIN mp_outcomes o USING (project_ref,merge_sha);

SELECT s.project_ref,s.repository,s.status,s.szz_rows,s.unresolved_szz_rows,
       r.available_merges,count(f.merge_sha) AS sampled_merges,
       count(f.merge_sha) FILTER (WHERE f.status='eligible') AS eligible_merges
FROM merge_pilot_project_status s LEFT JOIN merge_pilot_runs r USING (project_ref)
LEFT JOIN merge_pilot_features f USING (project_ref)
GROUP BY s.project_ref,s.repository,s.status,s.szz_rows,s.unresolved_szz_rows,r.available_merges
ORDER BY s.repository,s.project_ref;
COMMIT;
