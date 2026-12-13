package com.uj.graph.dag_trajectory.controller;

import com.uj.graph.dag_trajectory.service.MergePilotCodeChangeService;
import java.io.IOException;
import java.util.Map;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
public class MergePilotController {
    private final MergePilotCodeChangeService service;

    public MergePilotController(MergePilotCodeChangeService service) {
        this.service = service;
    }

    @PostMapping("/github-projects/{projectRef}/merge-pilot/code-changes")
    public Map<String, Object> extract(@PathVariable String projectRef) throws IOException {
        return service.extract(projectRef);
    }
}
