-- One row per eligible and measured merge. Run validation before exporting.
-- Export the result grid as CSV using your SQL client.
SELECT r.project_ref,r.repository,r.head_sha,r.captured_at,
       r.observed_through,r.followup_days,f.merge_sha,
       extract(epoch FROM f.merge_time)::bigint AS merge_epoch,
       f.first_parent,f.second_parent,f.merge_base,
       f.first_only_commits,f.second_only_commits,
       f.first_nested_merges,f.second_nested_merges,f.base_to_merge_seconds,
       c.first_changed_paths,c.second_changed_paths,c.overlapping_paths,
       c.integrated_changed_paths,c.integrated_additions,c.integrated_deletions,
       c.integrated_nontext_paths,f.candidate_bic_commits,f.candidate_bug_issues,
       (f.candidate_bic_commits>0)::integer AS has_candidate_bic
FROM merge_pilot_runs r JOIN merge_pilot_features f USING (project_ref)
JOIN merge_pilot_code_changes c USING (project_ref,merge_sha)
JOIN project_graphs g USING (project_ref)
JOIN merge_pilot_project_status s USING (project_ref)
WHERE s.status='ready' AND f.status='eligible' AND g.source_project_ref IS NULL
  AND g.graph_json::jsonb->>'headSha'=r.head_sha
  AND NOT EXISTS (SELECT 1 FROM merge_pilot_features missing
      LEFT JOIN merge_pilot_code_changes measured USING (project_ref,merge_sha)
      WHERE missing.project_ref=r.project_ref AND missing.status='eligible' AND measured.merge_sha IS NULL)
ORDER BY r.project_ref,f.merge_time,f.merge_sha;
