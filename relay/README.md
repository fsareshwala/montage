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

If this is a fresh project without `MP_API_SECRET`, set it in Secret Manager first:

```bash
cd relay
firebase functions:secrets:set MP_API_SECRET --project montage-91827
```

Verify pre-flight checks (`--dry-run`) or deploy the relay non-interactively (runs tests, checks Swift/JS schema parity and `MP_API_SECRET`, enforces the Cloud Logging exclusion and 1-day Artifact Registry cleanup policy, deploys `collect`, and smoke-checks the endpoint):

```bash
./relay/release.sh --dry-run
./relay/release.sh
```
