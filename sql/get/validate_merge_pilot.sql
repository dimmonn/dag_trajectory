-- First result: run provenance and sample coverage.
SELECT r.project_ref, r.repository, r.head_sha, r.start_at, r.end_at,
       r.observed_through, r.followup_days, r.available_merges, r.sample_limit,
       r.szz_rows, count(f.merge_sha) AS sampled_merges,
       count(*) FILTER (WHERE f.status='eligible') AS eligible_merges,
       count(c.merge_sha) AS measured_merges,
       count(*) FILTER (WHERE f.status='eligible' AND f.candidate_bic_commits>0) AS positive_merges,
       (g.graph_json::jsonb->>'headSha' IS NOT DISTINCT FROM r.head_sha) AS current_head_matches
FROM merge_pilot_runs r LEFT JOIN merge_pilot_features f USING (project_ref)
LEFT JOIN merge_pilot_code_changes c USING (project_ref,merge_sha)
LEFT JOIN project_graphs g USING (project_ref)
GROUP BY r.project_ref,g.graph_json ORDER BY r.project_ref;

-- Second result: exclusion counts.
SELECT project_ref,status,count(*) AS merges
FROM merge_pilot_features GROUP BY project_ref,status ORDER BY project_ref,status;

-- Third result: anomalies; expect zero rows after JGit extraction.
SELECT f.project_ref,f.merge_sha,'invalid_or_missing_measurements' AS problem
FROM merge_pilot_features f LEFT JOIN merge_pilot_code_changes c USING (project_ref,merge_sha)
JOIN merge_pilot_runs r USING (project_ref)
WHERE f.status='eligible' AND (
    c.merge_sha IS NULL OR f.merge_base IS NULL OR f.parent_count<>2
    OR f.first_only_commits IS NULL OR f.first_only_commits<=0
    OR f.second_only_commits IS NULL OR f.second_only_commits<=0
    OR f.first_nested_merges IS NULL OR f.first_nested_merges>f.first_only_commits
    OR f.second_nested_merges IS NULL OR f.second_nested_merges>f.second_only_commits
    OR f.base_to_merge_seconds IS NULL OR f.base_to_merge_seconds<0
    OR f.candidate_bic_commits IS NULL OR f.candidate_bic_commits<0
    OR f.candidate_bic_commits>f.second_only_commits+1
    OR f.candidate_bug_issues IS NULL OR f.candidate_bug_issues<0
    OR (f.candidate_bic_commits=0)<>(f.candidate_bug_issues=0)
    OR f.merge_time<r.start_at OR f.merge_time>=r.end_at
    OR f.merge_time+r.followup_days*INTERVAL '24 hours'>r.observed_through
)
UNION ALL
SELECT f.project_ref,f.merge_sha,'excluded_merge_has_code_changes'
FROM merge_pilot_features f JOIN merge_pilot_code_changes c USING (project_ref,merge_sha)
WHERE f.status<>'eligible';
