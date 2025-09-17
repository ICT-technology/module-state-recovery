# Module State Recovery Script (Educational Use Only)

⚠️ Disclaimer: This script exists for educational purposes only. It must not be used in production environments. *ICT.technology KLG* expressly rejects any liability for damages, data loss, or outages resulting from the use or misuse of this script.

The script demonstrates techniques for handling Terraform state inconsistencies with a safety-first workflow: state backup, plan analysis, module scope detection, optional “mv-first” state migration via a mapping file, negative filtering via a keep list, and a strict dry-run and review gate. It is intended to help engineers understand advanced state surgery scenarios. Commercial usage is prohibited under the license.

---

## What’s New

* Strict delete filter with `STRICT_DELETES=1` to scope work to destructive changes only.
* Double “dead-man’s switch”: require both `CONFIRM=1` and `I_UNDERSTAND=YES`, or use `CONFIRM=review` for interactive, address-by-address prompts.
* Signal traps for `INT` and `TERM` with best-effort cleanup and clear guidance on partial operations.
* `moves.txt` is now **TAB-separated** for robust parsing, even if addresses contain spaces.
* `keep.txt` negative list to exclude specific addresses from `mv` or `rm`.
* Remote backend safety note to avoid concurrent operations.
* Post-change re-plan and short report listing potential re-imports.
* Optional provider lock via `terraform providers lock` to reduce provider drift.
* Configurable binaries and platforms: `TF_BIN`, `JQ_BIN`, `LOCK_PLATFORMS`.

---

## Requirements

* Terraform CLI available as `terraform` or set `TF_BIN=/path/to/terraform`
* `jq` 1.6+ available as `jq` or set `JQ_BIN=/path/to/jq`
* A working Terraform configuration and initialized backend

---

## Quick Start

Dry-run preview (no changes):

```bash
./module-state-recovery.sh
```

Enforce “mv-first” with a TAB-separated `moves.txt` and run interactively (prompt per operation):

```bash
CONFIRM=review ./module-state-recovery.sh
```

Apply changes non-interactively with the double guard:

```bash
CONFIRM=1 I_UNDERSTAND=YES ./module-state-recovery.sh
```

Restrict to destructive module scopes only:

```bash
STRICT_DELETES=1 CONFIRM=review ./module-state-recovery.sh
```

Lock providers for reproducibility after operations:

```bash
LOCK_PLATFORMS="linux_amd64,linux_arm64" CONFIRM=1 I_UNDERSTAND=YES ./module-state-recovery.sh
```

---

## How It Works

* State backup
  A JSON snapshot of your current Terraform state is saved before any operation.

* Plan and JSON export
  The script runs `terraform plan` and exports it to JSON for analysis.

* Candidate module scopes
  From the plan’s `resource_changes`, module scopes with changes are detected. With `STRICT_DELETES=1`, only scopes containing delete actions are considered.

* Target addresses
  All state addresses under the changing module scopes are enumerated and de-duplicated. An optional `keep.txt` excludes addresses you do not want touched.

* mv-first with `moves.txt`
  If present, `moves.txt` defines safe renames using `terraform state mv` before any removals.

* Preview and gating
  By default, the script only previews what would happen. To execute, either enable interactive review with `CONFIRM=review` or use the double guard `CONFIRM=1 I_UNDERSTAND=YES`.

* Cleanup of residuals
  After `mv` operations, remaining addresses in scope can be removed from state. A post-operation snapshot is saved.

* Post-plan report
  The script re-plans and prints a short list of potential imports (addresses with create/replace) to guide follow-up `terraform import` steps.

* Provider locking (optional)
  If `LOCK_PLATFORMS` is set, the script runs `terraform providers lock -platform=...` to minimize provider drift.

---

## Input Files

### `moves.txt` (TAB-separated)

Each non-comment line defines a move operation:

```
SRC<TAB>DEST
```

Example:

```
module.network.oci_core_subnet.this["subnet-app"]	module.vpc.oci_core_subnet.this["subnet-app"]
```

This keeps existing cloud resources by remapping their state address instead of re-creating them.

### `keep.txt`

One address per line to exclude from any change. Lines starting with `#` are ignored.

Example:

```
# never touch these
module.vpc.oci_core_network_security_group.this["core"]
module.vpc.oci_core_vcn.this
```

---

## Execution Modes

* Default (preview only)
  Prints candidate module scopes, affected state addresses, and planned moves. No changes applied.

* `CONFIRM=review`
  Interactive, prompts `mv?` and `rm?` per address. Ignores `CONFIRM=1`.

* `CONFIRM=1 I_UNDERSTAND=YES`
  Non-interactive execution. Applies moves first, then removes residual addresses.

* `STRICT_DELETES=1`
  Narrows scope to module paths where the plan contains delete actions.

---

## Worked Example: Using `moves.txt`

You renamed a module from `module.network` to `module.vpc`. Terraform now perceives resources as new, although they already exist.

1. Identify addresses

```bash
terraform state list
```

You see:

```
module.network.oci_core_subnet.this["subnet-app"]
```

In code, you now expect:

```
module.vpc.oci_core_subnet.this["subnet-app"]
```

2. Create `moves.txt` (TAB-separated)

```
module.network.oci_core_subnet.this["subnet-app"]	module.vpc.oci_core_subnet.this["subnet-app"]
```

3. Dry-run

```bash
./module-state-recovery.sh
```

Preview example:

```
[preview] Planned moves:
  terraform state mv module.network.oci_core_subnet.this["subnet-app"] module.vpc.oci_core_subnet.this["subnet-app"]
```

4. Apply

Interactive:

```bash
CONFIRM=review ./module-state-recovery.sh
```

Non-interactive with double guard:

```bash
CONFIRM=1 I_UNDERSTAND=YES ./module-state-recovery.sh
```

No resources in the cloud are destroyed, downtime is avoided.

---

## Operational Safety Notes

* Remote backends and concurrency
  Ensure there are no concurrent Terraform runs. Rely on backend locking and avoid parallel plans/applies.

* Signals and partial operations
  Interruptions trigger cleanup and a warning. Review the pre/post state snapshots and the terminal log before proceeding.

* Aftercare
  Update module source and version pins as needed, then:

  ```bash
  terraform init -upgrade && terraform plan
  # import where required:
  terraform import <addr> <id>
  ```

* Provider drift
  Consider locking providers for your target platforms:

  ```bash
  terraform providers lock -platform=linux_amd64 -platform=linux_arm64
  ```

---

## Configuration via Environment Variables

* `STRICT_DELETES=1` - consider only delete actions when selecting module scopes
* `CONFIRM=review` - interactive mode with per-operation prompts
* `CONFIRM=1` and `I_UNDERSTAND=YES` - non-interactive execution gate
* `LOCK_PLATFORMS="linux_amd64,linux_arm64"` - lock providers for these platforms
* `TF_BIN=/path/to/terraform` - override Terraform binary
* `JQ_BIN=/path/to/jq` - override jq binary

---

## Support

For issues, questions, or contributions, please contact:

Author: Ralf Ramge ([ralf.ramge@ict.technology](mailto:ralf.ramge@ict.technology))
Company: *ICT.technology KLG* ([https://ict.technology](https://ict.technology))

---

## License

**Business Source License (BSL) - Non-Commercial Use Only**

This software is licensed under the Business Source License 1.1. You may use this software for non-commercial purposes only. Commercial use requires a separate license agreement.

For commercial licensing inquiries, please contact: [ralf.ramge@ict.technology](mailto:ralf.ramge@ict.technology)

Business Source License 1.1

Copyright (c) 2025 *ICT.technology KLG*

Licensed under the Business Source License 1.1 (the "License"); you may not use this file except in compliance with the License.

Non-commercial use of this software is permitted.

For commercial use, please contact [ralf.ramge@ict.technology](mailto:ralf.ramge@ict.technology)
The full license text is available at: [https://mariadb.com/bsl11/](https://mariadb.com/bsl11/)

