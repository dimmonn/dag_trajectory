package com.uj.graph.dag_trajectory.service;

import java.io.IOException;
import java.nio.file.Path;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import org.eclipse.jgit.api.Git;
import org.eclipse.jgit.diff.DiffEntry;
import org.eclipse.jgit.diff.DiffFormatter;
import org.eclipse.jgit.diff.Edit;
import org.eclipse.jgit.lib.FileMode;
import org.eclipse.jgit.lib.ObjectId;
import org.eclipse.jgit.patch.FileHeader;
import org.eclipse.jgit.revwalk.RevCommit;
import org.eclipse.jgit.revwalk.RevWalk;
import org.eclipse.jgit.util.io.DisabledOutputStream;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/** Extract only missing tree-diff measurements; SQL owns graph and outcome construction. */
@Service
public class MergePilotCodeChangeService {
    private final JdbcTemplate jdbc;
    private final Path cloneRoot;

    public MergePilotCodeChangeService(JdbcTemplate jdbc,
            @Value("${github.clone.root:${user.home}/.dag_trajectory/repos}") String cloneRoot) {
        this.jdbc = jdbc;
        this.cloneRoot = Path.of(cloneRoot);
    }

    private record Run(String repository, String head) {}
    private record Merge(String sha, String first, String second, String base) {}
    record Change(Set<String> paths, long additions, long deletions, long nontext) {}

    @Transactional
    public Map<String, Object> extract(String projectRef) throws IOException {
        // A rebuild acquires a conflicting table lock; keep the run stable during extraction.
        List<Run> runs = jdbc.query("""
                SELECT repository, head_sha FROM merge_pilot_runs
                WHERE project_ref=? FOR UPDATE
                """, (rs, i) -> new Run(rs.getString(1), rs.getString(2)), projectRef);
        if (runs.size() != 1) {
            throw new IllegalArgumentException("Run build_merge_pilot_features.sql first for " + projectRef);
        }
        Run run = runs.getFirst();
        if (!run.repository().matches("[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+")
                || List.of(run.repository().split("/")).stream().anyMatch(s -> s.equals(".") || s.equals(".."))) {
            throw new IllegalStateException("Invalid stored repository identity");
        }
        String currentHead = jdbc.queryForObject("""
                SELECT graph_json::jsonb->>'headSha' FROM project_graphs
                WHERE project_ref=? AND source_project_ref IS NULL
                """, String.class, projectRef);
        if (!run.head().equals(currentHead)) {
            throw new IllegalStateException("Graph changed; rebuild the SQL pilot");
        }
        List<Merge> merges = jdbc.query("""
                SELECT merge_sha, first_parent, second_parent, merge_base
                FROM merge_pilot_features WHERE project_ref=? AND status='eligible'
                ORDER BY merge_sha
                """, (rs, i) -> new Merge(rs.getString(1), rs.getString(2),
                        rs.getString(3), rs.getString(4)), projectRef);
        if (merges.isEmpty()) {
            throw new IllegalStateException("No eligible merges in the SQL pilot");
        }
        Path path = cloneRoot.resolve(run.repository());
        try (Git git = Git.open(path.toFile());
             RevWalk walk = new RevWalk(git.getRepository());
             DiffFormatter formatter = new DiffFormatter(DisabledOutputStream.INSTANCE)) {
            formatter.setRepository(git.getRepository());
            formatter.setDetectRenames(false);
            walk.parseCommit(ObjectId.fromString(run.head()));
            for (Merge m : merges) {
                RevCommit merge = walk.parseCommit(ObjectId.fromString(m.sha()));
                RevCommit first = walk.parseCommit(ObjectId.fromString(m.first()));
                RevCommit second = walk.parseCommit(ObjectId.fromString(m.second()));
                RevCommit base = walk.parseCommit(ObjectId.fromString(m.base()));
                if (merge.getParentCount() != 2
                        || !merge.getParent(0).getId().equals(first.getId())
                        || !merge.getParent(1).getId().equals(second.getId())) {
                    throw new IllegalStateException("Stored parents differ from local Git: " + m.sha());
                }
                Change left = measure(formatter, base, first, false);
                Change right = measure(formatter, base, second, false);
                Change integrated = measure(formatter, first, merge, true);
                Set<String> overlap = new HashSet<>(left.paths());
                overlap.retainAll(right.paths());
                jdbc.update("""
                        INSERT INTO merge_pilot_code_changes (
                            project_ref, merge_sha, first_changed_paths, second_changed_paths,
                            overlapping_paths, integrated_changed_paths, integrated_additions,
                            integrated_deletions, integrated_nontext_paths)
                        VALUES (?,?,?,?,?,?,?,?,?)
                        ON CONFLICT (project_ref,merge_sha) DO UPDATE SET
                            first_changed_paths=EXCLUDED.first_changed_paths,
                            second_changed_paths=EXCLUDED.second_changed_paths,
                            overlapping_paths=EXCLUDED.overlapping_paths,
                            integrated_changed_paths=EXCLUDED.integrated_changed_paths,
                            integrated_additions=EXCLUDED.integrated_additions,
                            integrated_deletions=EXCLUDED.integrated_deletions,
                            integrated_nontext_paths=EXCLUDED.integrated_nontext_paths
                        """, projectRef, m.sha(), left.paths().size(), right.paths().size(),
                        overlap.size(), integrated.paths().size(), integrated.additions(),
                        integrated.deletions(), integrated.nontext());
            }
        } catch (IOException e) {
            // Unchecked exception ensures rollback of the complete extraction.
            throw new IllegalStateException("Could not extract local Git changes for " + projectRef, e);
        }
        return Map.of("projectRef", projectRef, "headSha", run.head(), "measuredMerges", merges.size());
    }

    static Change measure(DiffFormatter formatter, RevCommit from, RevCommit to,
                          boolean countLines) throws IOException {
        Set<String> paths = new HashSet<>();
        long added = 0, deleted = 0, nontext = 0;
        for (DiffEntry entry : formatter.scan(from, to)) {
            String path = DiffEntry.DEV_NULL.equals(entry.getNewPath())
                    ? entry.getOldPath() : entry.getNewPath();
            paths.add(path);
            if (!countLines) {
                continue;
            }
            // Gitlinks/symlinks and other nonregular entries are not source text.
            if (!regularOrMissing(entry.getOldMode()) || !regularOrMissing(entry.getNewMode())) {
                nontext++;
                continue;
            }
            FileHeader header = formatter.toFileHeader(entry);
            if (header.getPatchType() != FileHeader.PatchType.UNIFIED) {
                nontext++;
                continue;
            }
            for (Edit edit : header.toEditList()) {
                added += edit.getLengthB();
                deleted += edit.getLengthA();
            }
        }
        return new Change(Set.copyOf(paths), added, deleted, nontext);
    }

    private static boolean regularOrMissing(FileMode mode) {
        return mode.equals(FileMode.MISSING) || mode.equals(FileMode.REGULAR_FILE)
                || mode.equals(FileMode.EXECUTABLE_FILE);
    }
}
