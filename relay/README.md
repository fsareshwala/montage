# Montage Analytics Relay

Stateless Firebase Cloud Function (2nd Gen) that forwards Montage Share Extension analytics events to the Google Analytics 4 Measurement Protocol so the Measurement Protocol API secret never ships inside the iOS app.

## Privacy & Security Guarantees

- **App Attest verification:** Every request must include a valid `X-Firebase-AppCheck` token issued for Montage's Firebase app (`1:577482600282:ios:833fd8cf9b653eb1cb0d63`).
- **Strict allowlist:** Only Montage's 29 known `AnalyticsEvent` names, 9 `AnalyticsUserProperty` names, scalar parameter types, and bounded batch/timestamp ranges are accepted.
- **Per-instance rate limiting:** Caps each `app_instance_id` at 120 events per 60-second window per function instance.
- **No stored logs of IPs or payloads:** Request bodies, `app_instance_id` values, tokens, and IP addresses are never logged; Cloud Logging excludes `run.googleapis.com%2Frequests` so Google Cloud does not persist client IPs.
- **Coarse geolocation only:** Client IPv4 addresses are truncated to `/24` and IPv6 addresses to `/48` in memory before passing `ip_override` to Google Analytics.

## Commands

Run unit tests locally (requires Node.js 22):

```bash
cd relay/functions
npm install
npm test
```

Configure the Measurement Protocol secret in Secret Manager and deploy to `montage-91827`:

```bash
cd relay
firebase functions:secrets:set MP_API_SECRET --project montage-91827
firebase deploy --only functions --project montage-91827
firebase functions:artifacts:setpolicy --location us-central1 --days 1 --project montage-91827 --force
```

Ensure Cloud Run HTTP request logs remain excluded in Cloud Logging:

```bash
gcloud logging sinks update _Default \
  --project montage-91827 \
  --add-exclusion='name=no-cloud-run-request-logs,description=Do not store client IPs from relay HTTP request logs,filter=logName:"run.googleapis.com%2Frequests"'
```
