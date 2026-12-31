# GitHub Labels for ystack

Choose a `type:`, `area:`, `priority:`, and `status:` for each issue and pull request.
Use `area:cli` for workflows and contributor tools, and `area:build` for bundle
generation, validation, and releases.

## Label Families

A dash means the label has no description on GitHub.

| Label                 | Family     | Description                                         |
| --------------------- | ---------- | --------------------------------------------------- |
| `type:bug`            | type       | Something isn't working                             |
| `type:build`          | type       | Build, release, generation, or validation work item |
| `type:chore`          | type       | —                                                   |
| `type:ci`             | type       | —                                                   |
| `type:compatibility`  | type       | Cross-target compatibility work item                |
| `type:docs`           | type       | Documentation work item                             |
| `type:feature`        | type       | Feature work item                                   |
| `type:perf`           | type       | Performance improvement                             |
| `type:refactor`       | type       | Refactor or internal cleanup work item              |
| `type:security`       | type       | Security fix or audit                               |
| `type:test`           | type       | Adding or fixing tests                              |
| `area:build`          | area       | Build, generation, validation, and release surface  |
| `area:cli`            | area       | CLI, workflow, and contributor tooling surface      |
| `area:dashboard`      | area       | —                                                   |
| `area:db`             | area       | —                                                   |
| `area:executors`      | area       | —                                                   |
| `area:oauth`          | area       | —                                                   |
| `area:providers`      | area       | —                                                   |
| `priority:critical`   | priority   | Must fix immediately                                |
| `priority:high`       | priority   | High priority                                       |
| `priority:low`        | priority   | Low priority                                        |
| `priority:medium`     | priority   | Medium priority                                     |
| `status:blocked`      | status     | Blocked by external factor                          |
| `status:in-progress`  | status     | Actively being worked on                            |
| `status:needs-info`   | status     | Needs more information or follow-up research        |
| `status:needs-triage` | status     | Needs initial triage                                |
| `phase:0`             | phase      | Phase 0 workstream                                  |
| `phase:1`             | phase      | Phase 1 workstream                                  |
| `phase:2`             | phase      | Phase 2 workstream                                  |
| `phase:3`             | phase      | Phase 3 workstream                                  |
| `phase:4`             | phase      | Phase 4 workstream                                  |
| `phase:5`             | phase      | Phase 5 workstream                                  |
| `feat:yci`            | feat       | yci plugin (infra briefcase)                        |
| `release:v5.2.x`      | release    | Target next minor release v5.2.x                    |
| `source:prd`          | source     | From PRD output                                     |
| `bug`                 | standalone | Something isn't working                             |
| `deferred`            | standalone | Explicitly deferred                                 |
| `documentation`       | standalone | Improvements or additions to documentation          |
| `duplicate`           | standalone | This issue or pull request already exists           |
| `enhancement`         | standalone | New feature or request                              |
| `Feature`             | standalone | —                                                   |
| `good first issue`    | standalone | Good for newcomers                                  |
| `help wanted`         | standalone | Extra attention is needed                           |
| `Improvement`         | standalone | —                                                   |
| `invalid`             | standalone | This doesn't seem right                             |
| `Needs Yandy`         | standalone | Parked at green for Yandy's review; do not merge    |
| `question`            | standalone | Further information is requested                    |
| `tracking`            | standalone | Tracking/epic issue                                 |
| `wontfix`             | standalone | This will not be worked on                          |

## Apply with `gh label create`

Run `gh label list --limit 200` first. Run only the commands for missing labels.

```bash
gh label create "type:bug" --color "d73a4a" --description "Something isn't working"
gh label create "type:build" --color "c2e0c6" --description "Build, release, generation, or validation work item"
gh label create "type:chore" --color "ededed"
gh label create "type:ci" --color "ededed"
gh label create "type:compatibility" --color "c2e0c6" --description "Cross-target compatibility work item"
gh label create "type:docs" --color "c2e0c6" --description "Documentation work item"
gh label create "type:feature" --color "c2e0c6" --description "Feature work item"
gh label create "type:perf" --color "f9d0c4" --description "Performance improvement"
gh label create "type:refactor" --color "c2e0c6" --description "Refactor or internal cleanup work item"
gh label create "type:security" --color "ee0701" --description "Security fix or audit"
gh label create "type:test" --color "bfd4f2" --description "Adding or fixing tests"
gh label create "area:build" --color "1d76db" --description "Build, generation, validation, and release surface"
gh label create "area:cli" --color "1d76db" --description "CLI, workflow, and contributor tooling surface"
gh label create "area:dashboard" --color "ededed"
gh label create "area:db" --color "ededed"
gh label create "area:executors" --color "ededed"
gh label create "area:oauth" --color "ededed"
gh label create "area:providers" --color "ededed"
gh label create "priority:critical" --color "b60205" --description "Must fix immediately"
gh label create "priority:high" --color "d73a4a" --description "High priority"
gh label create "priority:low" --color "0e8a16" --description "Low priority"
gh label create "priority:medium" --color "f97316" --description "Medium priority"
gh label create "status:blocked" --color "d93f0b" --description "Blocked by external factor"
gh label create "status:in-progress" --color "0e8a16" --description "Actively being worked on"
gh label create "status:needs-info" --color "e4e669" --description "Needs more information or follow-up research"
gh label create "status:needs-triage" --color "e4e669" --description "Needs initial triage"
gh label create "phase:0" --color "6f42c1" --description "Phase 0 workstream"
gh label create "phase:1" --color "6f42c1" --description "Phase 1 workstream"
gh label create "phase:2" --color "6f42c1" --description "Phase 2 workstream"
gh label create "phase:3" --color "6f42c1" --description "Phase 3 workstream"
gh label create "phase:4" --color "6f42c1" --description "Phase 4 workstream"
gh label create "phase:5" --color "6f42c1" --description "Phase 5 workstream"
gh label create "feat:yci" --color "1d76db" --description "yci plugin (infra briefcase)"
gh label create "release:v5.2.x" --color "1D76DB" --description "Target next minor release v5.2.x"
gh label create "source:prd" --color "bfd4f2" --description "From PRD output"
gh label create "bug" --color "d73a4a" --description "Something isn't working"
gh label create "deferred" --color "d4c5f9" --description "Explicitly deferred"
gh label create "documentation" --color "0075ca" --description "Improvements or additions to documentation"
gh label create "duplicate" --color "cfd3d7" --description "This issue or pull request already exists"
gh label create "enhancement" --color "a2eeef" --description "New feature or request"
gh label create "Feature" --color "ededed"
gh label create "good first issue" --color "7057ff" --description "Good for newcomers"
gh label create "help wanted" --color "008672" --description "Extra attention is needed"
gh label create "Improvement" --color "ededed"
gh label create "invalid" --color "e4e669" --description "This doesn't seem right"
gh label create "Needs Yandy" --color "d93f0b" --description "Parked at green for Yandy's review; do not merge"
gh label create "question" --color "d876e3" --description "Further information is requested"
gh label create "tracking" --color "0075ca" --description "Tracking/epic issue"
gh label create "wontfix" --color "ffffff" --description "This will not be worked on"
```
