"use strict";

// Montage analytics relay.
//
// Accepts Share Extension analytics from genuine Montage installs (verified with Firebase App
// Check / App Attest), validates them against a strict allowlist, rate-limits per instance, and
// forwards them to the GA4 Measurement Protocol. The Measurement Protocol API secret lives only
// in Google Secret Manager.
//
// Privacy: request bodies, app_instance_id values, tokens, and client IPs are never logged or
// stored. Client IPs are truncated in memory (/24 for IPv4, /48 for IPv6) before forwarding to GA
// solely for coarse country-level geolocation.

const { onRequest } = require("firebase-functions/https");
const { defineSecret, defineString } = require("firebase-functions/params");
const { initializeApp } = require("firebase-admin/app");
const { getAppCheck } = require("firebase-admin/app-check");
const {
  LIMITS,
  ValidationError,
  validateRequestBody,
  createRateLimiter,
  truncateIp,
  buildMeasurementProtocolPayload,
} = require("./relay");

initializeApp();

const MP_API_SECRET = defineSecret("MP_API_SECRET");
const GA_FIREBASE_APP_ID = defineString("GA_FIREBASE_APP_ID");
const rateLimiter = createRateLimiter();

function clientIp(req) {
  const forwarded = req.get("x-forwarded-for");
  if (typeof forwarded === "string" && forwarded.length > 0) {
    return forwarded.split(",")[0].trim();
  }

  return req.ip;
}

exports.collect = onRequest(
  {
    region: "us-central1",
    secrets: [MP_API_SECRET],
    invoker: "public",
    maxInstances: 2,
    concurrency: 40,
    memory: "256MiB",
    timeoutSeconds: 10,
  },
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).end();
      return;
    }

    if (!req.is("application/json") || !req.rawBody || req.rawBody.length > LIMITS.maxBodyBytes) {
      res.status(400).end();
      return;
    }

    const token = req.get("x-firebase-appcheck");
    if (!token) {
      res.status(401).end();
      return;
    }

    try {
      const claims = await getAppCheck().verifyToken(token);
      if (claims.appId !== GA_FIREBASE_APP_ID.value()) {
        console.warn("relay: app check token for unexpected app");
        res.status(401).end();
        return;
      }
    } catch {
      console.warn("relay: app check verification failed");
      res.status(401).end();
      return;
    }

    let validated;
    try {
      validated = validateRequestBody(req.body, Date.now() * 1000);
    } catch (error) {
      if (error instanceof ValidationError) {
        console.warn(`relay: rejected body (${error.message})`);
        res.status(400).json({ error: error.message });
        return;
      }

      throw error;
    }

    if (!rateLimiter.allow(validated.appInstanceId, validated.events.length, Date.now())) {
      console.warn("relay: rate limit exceeded");
      res.status(429).end();
      return;
    }

    const payload = buildMeasurementProtocolPayload(validated, truncateIp(clientIp(req)));
    const url =
      "https://www.google-analytics.com/mp/collect" +
      `?api_secret=${encodeURIComponent(MP_API_SECRET.value())}` +
      `&firebase_app_id=${encodeURIComponent(GA_FIREBASE_APP_ID.value())}`;

    let upstream;
    try {
      upstream = await fetch(url, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify(payload),
        signal: AbortSignal.timeout(5000),
      });
    } catch {
      console.warn("relay: upstream request failed");
      res.status(502).end();
      return;
    }

    if (!upstream.ok) {
      console.warn(`relay: upstream status ${upstream.status}`);
      res.status(502).end();
      return;
    }

    console.info(`relay: forwarded ${validated.events.length} event(s)`);
    res.status(204).end();
  }
);
