#!/usr/bin/env bash
set -euo pipefail

DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    -n|--dry-run)
      DRY_RUN=1
      ;;
    -h|--help)
      cat <<'EOF'
Usage: ./relay/release.sh [--dry-run]

Deploys Montage's Share Extension analytics relay to Firebase project montage-91827.

Options:
  -n, --dry-run   Run pre-flight tests, schema/secret/logging checks, and live smoke checks
                  without deploying.
  -h, --help      Show this help message.
EOF
      exit 0
      ;;
    *)
      echo "Unknown option: $arg (use --help for usage)" >&2
      exit 1
      ;;
  esac
done

START_SECONDS=$SECONDS
RELAY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$RELAY_DIR/.." && pwd)"
project="montage-91827"
region="us-central1"
endpoint="https://$region-$project.cloudfunctions.net/collect"
log_exclusion_name="no-cloud-run-request-logs"

gcloud_cmd=(gcloud --project "$project" --quiet)
firebase_cmd=(firebase --project "$project")

log_step() {
  printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"
}

verify_schema_parity() {
  python3 - "$REPO_ROOT/Shared/AnalyticsService.swift" "$RELAY_DIR/functions/relay.js" <<'PY'
import re
import sys

swift_path, relay_path = sys.argv[1], sys.argv[2]
swift_src = open(swift_path, encoding="utf-8").read()
relay_src = open(relay_path, encoding="utf-8").read()

def extract_swift_names(enum_name):
  pattern = rf"enum {enum_name}.*?public var name: String \{{.*?switch self \{{(.*?)\n  \}}"
  match = re.search(pattern, swift_src, re.S)
  if not match:
    raise SystemExit(f"Could not find {enum_name}.name in {swift_path}")
  return set(re.findall(r'return "([^"]+)"', match.group(1)))

def extract_js_set(const_name):
  pattern = rf"const {const_name} = new Set\(\[([\s\S]*?)\]\);"
  match = re.search(pattern, relay_src)
  if not match:
    raise SystemExit(f"Could not find {const_name} in {relay_path}")
  return set(re.findall(r'"([^"]+)"', match.group(1)))

swift_events = extract_swift_names("AnalyticsEvent")
relay_events = extract_js_set("EVENT_NAMES")
swift_props = extract_swift_names("AnalyticsUserProperty")
relay_props = extract_js_set("USER_PROPERTY_NAMES")

if swift_events != relay_events:
  missing = sorted(swift_events - relay_events)
  extra = sorted(relay_events - swift_events)
  raise SystemExit(
    f"Event allowlist mismatch between Swift and relay.js (missing={missing}, extra={extra})"
  )

if swift_props != relay_props:
  missing = sorted(swift_props - relay_props)
  extra = sorted(relay_props - swift_props)
  raise SystemExit(
    f"User property allowlist mismatch between Swift and relay.js (missing={missing}, extra={extra})"
  )

print(f"Schema parity OK ({len(relay_events)} events, {len(relay_props)} user properties).")
PY
}

ensure_log_exclusion() {
  local has_exclusion
  has_exclusion="$(
    "${gcloud_cmd[@]}" logging sinks describe _Default --format=json | python3 -c '
import json, sys
sink = json.load(sys.stdin)
for ex in sink.get("exclusions", []):
  if ex.get("name") == "no-cloud-run-request-logs" and "run.googleapis.com%2Frequests" in ex.get("filter", ""):
    print("yes")
    break
'
  )"

  if [[ "$has_exclusion" == "yes" ]]; then
    log_step "[privacy] Cloud Logging exclusion '$log_exclusion_name' is active."
    return 0
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "Cloud Logging exclusion '$log_exclusion_name' is missing on project $project." >&2
    exit 1
  fi

  log_step "[privacy] Adding Cloud Logging exclusion '$log_exclusion_name'..."
  "${gcloud_cmd[@]}" logging sinks update _Default \
    --add-exclusion="name=$log_exclusion_name,description=Do not store client IPs from relay HTTP request logs,filter=logName:\"run.googleapis.com%2Frequests\""
}

smoke_check_endpoint() {
  local get_status post_status
  get_status="$(curl -s -o /dev/null -w '%{http_code}' "$endpoint")"
  post_status="$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' -d '{}' "$endpoint")"

  if [[ "$get_status" != "405" || "$post_status" != "401" ]]; then
    echo "Smoke check failed for $endpoint (GET=$get_status expected 405, POST=$post_status expected 401)" >&2
    exit 1
  fi

  log_step "[smoke] Verified $endpoint (GET=$get_status, unauthenticated POST=$post_status)."
}

log_step "Preparing analytics relay release for $project (dry-run: $DRY_RUN)"

# 1. Pre-flight verification: Node unit tests + Swift-to-JS schema parity.
log_step "[preflight] Running relay unit tests and Swift allowlist parity check..."
(cd "$RELAY_DIR/functions" && npm test)
verify_schema_parity

# 2. Confirm MP_API_SECRET exists with an enabled version without reading its value.
log_step "[secrets] Checking MP_API_SECRET in Secret Manager..."
enabled_versions="$("${gcloud_cmd[@]}" secrets versions list MP_API_SECRET \
  --filter="state=ENABLED" --format="value(name)" 2>/dev/null || true)"
if [[ -z "$enabled_versions" ]]; then
  echo "No ENABLED version found for MP_API_SECRET in $project." >&2
  echo "Run: cd \"$RELAY_DIR\" && firebase functions:secrets:set MP_API_SECRET --project $project" >&2
  exit 1
fi

# 3. Verify or apply the Cloud Run HTTP request log exclusion so IPs are never stored.
ensure_log_exclusion

# 4. Deploy function and ensure 1-day container cleanup policy.
if [[ "$DRY_RUN" -eq 0 ]]; then
  log_step "[deploy] Deploying Cloud Function collect to $project ($region)..."
  (cd "$RELAY_DIR" && "${firebase_cmd[@]}" deploy --only functions --non-interactive)

  log_step "[cleanup] Enforcing 1-day Artifact Registry image cleanup policy..."
  (cd "$RELAY_DIR" && "${firebase_cmd[@]}" functions:artifacts:setpolicy \
    --location "$region" --days 1 --force)
else
  log_step "[dry-run] Skipping firebase deploy and Artifact Registry policy update."
fi

# 5. Live endpoint smoke check.
smoke_check_endpoint

elapsed=$(( SECONDS - START_SECONDS ))
log_step "Relay release completed in ${elapsed}s."
