package com.uj.graph.dag_trajectory.controller;

import com.uj.graph.dag_trajectory.service.MergePilotCodeChangeService;
import java.io.IOException;
import java.util.Map;
import java.util.List;
import java.util.ArrayList;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
public class MergePilotController {
    private final MergePilotCodeChangeService service;
    private final JdbcTemplate jdbc;

    public MergePilotController(MergePilotCodeChangeService service, JdbcTemplate jdbc) {
        this.service = service;
        this.jdbc = jdbc;
    }

    @PostMapping("/github-projects/{projectRef}/merge-pilot/code-changes")
    public Map<String, Object> extract(@PathVariable String projectRef) throws IOException {
        return service.extract(projectRef);
    }
    /** Each invocation of the transactional service is independent. */
    @PostMapping("/github-projects/merge-pilot/code-changes")
    public Map<String, Object> extractAll() {
        List<String> refs = jdbc.queryForList("""
                SELECT project_ref FROM merge_pilot_project_status ORDER BY project_ref
                """, String.class);
        List<Map<String, Object>> outcomes = new ArrayList<>();
        int succeeded = 0, skipped = 0, failed = 0;
        for (String ref : refs) {
            String status = jdbc.queryForObject("""
                    SELECT status FROM merge_pilot_project_status WHERE project_ref=?
                    """, String.class, ref);
            if (!"ready".equals(status)) {
                outcomes.add(Map.of("projectRef", ref, "status", "skipped", "reason", status));
                skipped++;
                continue;
            }
            Long eligible = jdbc.queryForObject("""
                    SELECT count(*) FROM merge_pilot_features
                    WHERE project_ref=? AND status='eligible'
                    """, Long.class, ref);
            if (eligible == null || eligible == 0) {
                outcomes.add(Map.of("projectRef", ref, "status", "skipped", "reason", "no_eligible_merges"));
                skipped++;
                continue;
            }
            try {
                outcomes.add(Map.of("projectRef", ref, "status", "success", "result", service.extract(ref)));
                succeeded++;
            } catch (Exception e) {
                outcomes.add(Map.of("projectRef", ref, "status", "failed", "error",
                        e.getMessage() == null ? e.getClass().getSimpleName() : e.getMessage()));
                failed++;
            }
        }
        return Map.of("projectsFound", refs.size(), "succeeded", succeeded,
                "skipped", skipped, "failed", failed, "outcomes", outcomes);
    }
}
