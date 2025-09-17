#!/usr/bin/env bash
# module-state-recovery.sh (hardened)
#
# =============================================================================
# ICT.technology KLG - Module State Recovery Script (Educational Only)
#
# DISCLAIMER:
# This script is provided strictly for educational purposes.
# Do NOT use this script in production environments.
# ICT.technology KLG disclaims all warranties and liability for
# any damage, outage, or data loss caused by the use of this script.
#
# License: Business Source License (BSL) - Non-Commercial Use Only
# For commercial use, a separate license agreement is required.
# Contact: ralf.ramge@ict.technology
# =============================================================================

set -euo pipefail

# -----------------------------------------------------------------------------
# Configuration via environment variables
# -----------------------------------------------------------------------------
# STRICT_DELETES=1     -> consider only modules that contain delete actions
# CONFIRM=1            -> arm the script for actual changes
# I_UNDERSTAND=YES     -> second safety gate
# CONFIRM=review       -> interactive confirmation per operation (mv/rm), ignores CONFIRM=1
# LOCK_PLATFORMS=...   -> comma separated list for 'terraform providers lock -platform'
# JQ_BIN=jq            -> alternative path to jq
# TF_BIN=terraform     -> alternative path to terraform

JQ_BIN="${JQ_BIN:-jq}"
TF_BIN="${TF_BIN:-terraform}"

require() { command -v "$1" >/dev/null 2>&1 || { echo "[error] Missing dependency: $1" >&2; exit 1; }; }
require "$TF_BIN"
require "$JQ_BIN"

# -----------------------------------------------------------------------------
# Globals and cleanup
# -----------------------------------------------------------------------------
ts="$(date +%Y%m%d-%H%M%S)"
backup="state-backup-${ts}.json"
post_backup="state-post-${ts}.json"
planfile="tfplan"
planjson="tfplan.json"

partial_note_shown=0
cleanup() {
  # Best-effort cleanup of temporary files
  rm -f "$planfile" "$planjson" 2>/dev/null || true
}
trap 'echo; echo "[trap] Interrupted. Check backups and partial operations."; partial_note_shown=1; cleanup; exit 130' INT
trap 'cleanup' EXIT TERM

echo "[info] Starting module state recovery process..."

# 0) Show context
ws="$("$TF_BIN" workspace show 2>/dev/null || true)"
[[ -n "${ws}" ]] && echo "[info] Workspace: ${ws}"

# Warning for remote backends and concurrent access
echo "[warn] Ensure no concurrent runs. For remote backends, rely on state locking and avoid parallel plans/applies."

# 1) State backup
echo "[info] Backing up state to ${backup}"
$TF_BIN state pull > "${backup}"

# 2) Create plan (detailed-exitcode: 0=no changes, 2=changes)
echo "[info] Creating plan..."
set +e
$TF_BIN plan -out="$planfile" -no-color -detailed-exitcode
ec=$?
set -e
if [[ $ec -ne 0 && $ec -ne 2 ]]; then
  echo "[error] terraform plan failed (exit ${ec})" >&2
  exit $ec
fi

# 3) Export plan to JSON
echo "[info] Exporting plan to JSON..."
$TF_BIN show -no-color -json "$planfile" > "$planjson"

# 4) Extract module paths that contain changes
#    - STRICT_DELETES=1 considers only actual delete actions
#    - robust for jq 1.6: try/catch and match()? .string
if [[ "${STRICT_DELETES:-0}" == "1" ]]; then
  jq_filter='
    [
      .resource_changes[]
      | select(any(.change.actions[]; . == "delete"))
      | .address
      | (try (match("module\\.[^.]+") | .string) catch null)
    ]
    | map(select(. != null))
    | unique[]
  '
  echo "[info] STRICT_DELETES=1 enabled, selecting only delete actions."
else
  jq_filter='
    [
      .resource_changes[]
      | select(any(.change.actions[]; . != "no-op"))
      | .address
      | (try (match("module\\.[^.]+") | .string) catch null)
    ]
    | map(select(. != null))
    | unique[]
  '
fi

mapfile -t modules < <($JQ_BIN -r "${jq_filter}" "$planjson")

if ((${#modules[@]}==0)); then
  echo "[info] No changing module scopes detected. Nothing to do."
  cleanup
  exit 0
fi

echo "[info] Candidate modules with changes:"
printf '  - %s\n' "${modules[@]}"

# 5) Determine affected state addresses per module
echo "[info] Enumerating state addresses per module (preview):"
mapfile -t all_state < <($TF_BIN state list || true)

declare -a victims
if ((${#all_state[@]})); then
  for s in "${all_state[@]}"; do
    for m in "${modules[@]}"; do
      case "$s" in
        $m.*) victims+=("$s"); break;;
      esac
    done
  done
fi

# Deduplication
if ((${#victims[@]})); then
  readarray -t victims < <(printf '%s\n' "${victims[@]}" | sort -u)
fi

# 5a) Apply negative list keep.txt
declare -A keep
if [[ -f keep.txt ]]; then
  echo "[info] Found keep.txt, applying negative filter..."
  while IFS= read -r line; do
    [[ -z "$line" || "${line:0:1}" == "#" ]] && continue
    keep["$line"]=1
  done < keep.txt
  if ((${#victims[@]})); then
    tmp=()
    for addr in "${victims[@]}"; do
      if [[ -z "${keep[$addr]:-}" ]]; then
        tmp+=("$addr")
      else
        echo "[keep] Skipping ${addr}"
      fi
    done
    victims=("${tmp[@]}")
  fi
fi

if ((${#victims[@]}==0)); then
  echo "[info] No matching state addresses under the changing module scopes after keep-filter."
  cleanup
  exit 0
fi

printf '[preview] %d state addresses would be touched:\n' "${#victims[@]}"
printf '  %s\n' "${victims[@]}"

# 6) Optional: mv-first via mapping file moves.txt (TAB-separated: SRC<TAB>DEST)
declare -a mv_src mv_dst
if [[ -f moves.txt ]]; then
  echo "[info] Found moves.txt, preparing mv operations (TAB-separated)..."
  while IFS= read -r raw; do
    [[ -z "$raw" || "${raw:0:1}" == "#" ]] && continue
    # Warn if no TAB is present
    if [[ "$raw" != *$'\t'* ]]; then
      echo "[warn] moves.txt line without TAB separator, skipping: $raw" >&2
      continue
    fi
    IFS=$'\t' read -r src dest <<< "$raw"
    if [[ -n "${src:-}" && -n "${dest:-}" ]]; then
      mv_src+=("$src")
      mv_dst+=("$dest")
    else
      echo "[warn] Skipping malformed moves.txt line: $raw" >&2
    fi
  done < moves.txt

  if ((${#mv_src[@]})); then
    echo "[preview] Planned moves:"
    for ((i=0;i<${#mv_src[@]};i++)); do
      echo "  terraform state mv ${mv_src[$i]} ${mv_dst[$i]}"
    done
  fi
fi

# 7) Review/Dry-run gate
if [[ "${CONFIRM:-0}" != "1" && "${CONFIRM:-}" != "review" ]]; then
  echo "[safe] Dry-run only. Set CONFIRM=1 and I_UNDERSTAND=YES to enact moves/removals."
  echo "       Example: CONFIRM=1 I_UNDERSTAND=YES ./module-state-recovery.sh"
  cleanup
  exit 0
fi

if [[ "${CONFIRM:-}" == "review" ]]; then
  echo "[review] Interactive confirmation is enabled. You will be prompted per operation."
else
  if [[ "${I_UNDERSTAND:-NO}" != "YES" ]]; then
    echo "[safe] Second guard not acknowledged. Set I_UNDERSTAND=YES to proceed."
    cleanup
    exit 0
  fi
  echo "[warn] Proceeding with state surgery. This will modify your state."
fi

# Helper: interactive confirm
confirm_op() {
  local prompt="$1"
  if [[ "${CONFIRM:-}" == "review" ]]; then
    read -r -p "$prompt [y/N]: " ans
    [[ "${ans,,}" == "y" || "${ans,,}" == "yes" ]]
  else
    return 0
  fi
}

# 8) Apply changes
# 8a) First run mv operations, if any
if ((${#mv_src[@]})); then
  for ((i=0;i<${#mv_src[@]};i++)); do
    if confirm_op "[mv?] ${mv_src[$i]} -> ${mv_dst[$i]}"; then
      echo "[mv] ${mv_src[$i]} -> ${mv_dst[$i]}"
      $TF_BIN state mv "${mv_src[$i]}" "${mv_dst[$i]}"
    else
      echo "[skip] mv ${mv_src[$i]} -> ${mv_dst[$i]}"
    fi
  done
fi

# 8b) Remove remaining targets that were not moved via mv
declare -A moved
for src in "${mv_src[@]:-}"; do moved["$src"]=1; done

for addr in "${victims[@]}"; do
  if [[ -n "${moved[$addr]:-}" ]]; then
    continue
  fi
  if confirm_op "[rm?] ${addr}"; then
    echo "[rm] ${addr}"
    $TF_BIN state rm "${addr}"
  else
    echo "[skip] rm ${addr}"
  fi
done

# 9) Post-plan and short report
echo "[info] Re-planning after state changes..."
set +e
$TF_BIN plan -no-color -out="$planfile"
plan_ec=$?
set -e
if [[ $plan_ec -ne 0 && $plan_ec -ne 2 ]]; then
  echo "[warn] Post-change plan encountered issues (exit $plan_ec). Review manually."
else
  $TF_BIN show -no-color -json "$planfile" > "$planjson" || true
  # Heuristic short report: resources with create/replace as potential re-import candidates
  if [[ -s "$planjson" ]]; then
    echo "[report] Potential imports still required (create/replace actions):"
    $JQ_BIN -r '
      [
        .resource_changes[]
        | select(any(.change.actions[]; . == "create" or . == "replace"))
        | .address
      ] | unique[]?
    ' "$planjson" | sed 's/^/  - /' || true
  fi
fi

# 10) Next steps
echo "[next] Re-import with corrected module versions:"
echo "       - Update module sources/versions"
echo "       - Run: terraform init -upgrade && terraform plan"
echo "       - Use: terraform import <addr> <id> where needed"

# 11) Optional provider locking to minimize drift
if [[ -n "${LOCK_PLATFORMS:-}" ]]; then
  IFS=',' read -r -a plats <<< "$LOCK_PLATFORMS"
  args=()
  for p in "${plats[@]}"; do args+=( -platform="$p" ); done
  echo "[info] Locking providers for platforms: ${LOCK_PLATFORMS}"
  $TF_BIN providers lock "${args[@]}" || echo "[warn] Provider locking failed or unsupported."
else
  echo "[hint] Consider: terraform providers lock -platform=<os_arch>[, ...] to minimize provider drift."
fi

# 12) Final snapshot
echo "[info] Saving post-operation state to ${post_backup}"
$TF_BIN state pull > "${post_backup}"

cleanup
echo "[done] Module state recovery completed."
