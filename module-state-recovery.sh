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

require() { command -v "$1" >/dev/null 2>&1 || { echo "[error] Missing dependency: $1" >&2; exit 1; }; }
require terraform
require jq

echo "[info] Starting module state recovery process..."

# 0) Kontext anzeigen
ws="$(terraform workspace show 2>/dev/null || true)"
[[ -n "${ws}" ]] && echo "[info] Workspace: ${ws}"

# 1) State-Backup
ts="$(date +%Y%m%d-%H%M%S)"
backup="state-backup-${ts}.json"
echo "[info] Backing up state to ${backup}"
terraform state pull > "${backup}"

# 2) Plan erstellen (detailed-exitcode: 0=no changes, 2=changes)
echo "[info] Creating plan..."
set +e
terraform plan -out=tfplan -no-color -detailed-exitcode
ec=$?
set -e
if [[ $ec -ne 0 && $ec -ne 2 ]]; then
  echo "[error] terraform plan failed (exit ${ec})" >&2
  exit $ec
fi

# 3) Plan nach JSON exportieren
echo "[info] Exporting plan to JSON..."
terraform show -no-color -json tfplan > tfplan.json

# 4) Modulpfade extrahieren, die Änderungen enthalten
#    - robust für jq 1.6: try/catch und match()? .string
mapfile -t modules < <(jq -r '
  [
    .resource_changes[]
    | select(any(.change.actions[]; . != "no-op"))
    | .address
    | (try (match("module\\.[^.]+") | .string) catch null)
  ]
  | map(select(. != null))
  | unique[]
' tfplan.json)

if ((${#modules[@]}==0)); then
  echo "[info] No changing module scopes detected. Nothing to do."
  rm -f tfplan tfplan.json
  exit 0
fi

echo "[info] Candidate modules with changes:"
printf '  - %s\n' "${modules[@]}"

# 5) Betroffene State-Adressen je Modul ermitteln
echo "[info] Enumerating state addresses per module (preview):"
mapfile -t all_state < <(terraform state list || true)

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

# Deduplication - improved version
if ((${#victims[@]})); then
  readarray -t victims < <(printf '%s\n' "${victims[@]}" | sort -u)
fi

if ((${#victims[@]}==0)); then
  echo "[info] No matching state addresses under the changing module scopes."
  rm -f tfplan tfplan.json
  exit 0
fi

printf '[preview] %d state addresses would be touched:\n' "${#victims[@]}"
printf '  %s\n' "${victims[@]}"

# 6) Optional: mv-first über Mapping-Datei moves.txt (Zeilen: SRC DEST)
declare -a mv_src mv_dst
if [[ -f moves.txt ]]; then
  echo "[info] Found moves.txt, preparing mv operations..."
  while IFS= read -r line; do
    [[ -z "$line" || "${line:0:1}" == "#" ]] && continue
    
    # Use read to split on first whitespace - improved parsing
    if read -r src dest <<< "$line" && [[ -n "$src" && -n "$dest" ]]; then
      mv_src+=("$src")
      mv_dst+=("$dest")
    else
      echo "[warn] Skipping malformed moves.txt line: $line" >&2
    fi
  done < moves.txt

  if ((${#mv_src[@]})); then
    echo "[preview] Planned moves:"
    for ((i=0;i<${#mv_src[@]};i++)); do
      echo "  terraform state mv ${mv_src[$i]} ${mv_dst[$i]}"
    done
  fi
fi

# 7) Dry-Run-Schranke
if [[ "${CONFIRM:-0}" != "1" ]]; then
  echo "[safe] Dry-run only. Set CONFIRM=1 to enact moves/removals."
  echo "       Example: CONFIRM=1 ./module-state-recovery.sh"
  rm -f tfplan tfplan.json
  exit 0
fi

# 8) Änderungen durchführen
echo "[warn] Proceeding with state surgery. This will modify your state."

# 8a) Erst mv-Operationen, falls vorhanden
if ((${#mv_src[@]})); then
  for ((i=0;i<${#mv_src[@]};i++)); do
    echo "[mv] ${mv_src[$i]} -> ${mv_dst[$i]}"
    terraform state mv "${mv_src[$i]}" "${mv_dst[$i]}"
  done
fi

# 8b) Übrig gebliebene Opfer entfernen
#     Entferne nur, was nicht bereits via mv umgezogen wurde
declare -A moved
for src in "${mv_src[@]:-}"; do moved["$src"]=1; done

for addr in "${victims[@]}"; do
  if [[ -n "${moved[$addr]:-}" ]]; then
    continue
  fi
  echo "[rm] ${addr}"
  terraform state rm "${addr}"
done

# 9) Hinweis zu weiterem Vorgehen
echo "[next] Re-import with corrected module versions:"
echo "       - Update module sources/versions"
echo "       - Run: terraform init -upgrade && terraform plan"
echo "       - Use: terraform import <addr> <id> where needed"

# 10) Abschluss-Snapshot
post_backup="state-post-${ts}.json"
echo "[info] Saving post-operation state to ${post_backup}"
terraform state pull > "${post_backup}"

# Cleanup temporary files
rm -f tfplan tfplan.json

echo "[done] Module state recovery completed."
