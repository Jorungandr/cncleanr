# Large CSV workflow implementation plan

**Goal:** Deliver the approved six-milestone phase with streaming input/output,
explicit field rules, resumable checkpoints, reproducible runs and measured costs.

**Architecture:** Reuse the existing table parser as a pure batch operation.
Read logical CSV records through a base R text connection. Persist immutable
batch RDS objects and numbered checkpoints in an owned working directory.
Publish CSV outputs, summaries and a completed manifest after input validation.
Resume verifies input/configuration/package/tool identity and replays input to
the committed record boundary. A separate collector materializes small results.

**Contract:** Columns remain text on import. Duplicate IDs retain positions.
Streaming review order is source record then field. Formats are native, ratio
and percent_points. Per-field missing markers are explicit. UTF-8, GB18030 and
Latin-1 inputs are caller-selected. Numeric ratios retain their values and
explicit percentages retain fraction values. Percentage points are scaled once.
Each partial run is marked by its working directory and checkpoints. A completed
run contains checksums and version/configuration metadata.

1. Extract the shared table batch operation and verify all existing audits.
2. Implement configuration rules and streaming checkpoints/publication.
3. Verify multiline CSV, empty inputs, restarts, input changes, export failures,
   duplicate records and comparison with independent arithmetic expectations.
4. Add an RDS-configured command-line entry and bilingual runnable guides.
5. Validate retained/new attributed cases and 100k/1m/10m scaling. Record process
   peak working set separately from R heap and disk/result sizes.
6. Run complete package/platform checks and complete GitHub delivery. Evaluate
   readiness for an installed-package API from the resulting trial evidence.
