"use strict";

// Pure request validation, in-memory per-instance rate limiting, IP truncation, and GA4
// Measurement Protocol payload construction for the Montage analytics relay. Kept free of Firebase
// imports so it can be unit tested with `node --test`.

const EVENT_NAMES = new Set([
  "screen_view",
  "setting_changed",
  "photo_access_banner_shown",
  "open_system_settings_tapped",
  "about_action_tapped",
  "rating_prompt_action",
  "tap_other_app",
  "host_select_videos_tapped",
  "preset_action",
  "share_sheet_opened",
  "share_load_failed",
  "share_warning_shown",
  "share_clips_reordered",
  "share_clip_removed",
  "share_add_video_tapped",
  "share_videos_added",
  "share_auto_trim_toggled",
  "share_highlight_mode_changed",
  "share_background_music_changed",
  "share_preset_selected",
  "share_clip_mute_toggled",
  "share_clip_trimmed",
  "share_preview_opened",
  "share_dismissed",
  "merge_started",
  "merge_completed",
  "merge_failed",
  "source_cleanup_prompted",
  "shortcut_merge_executed",
]);

const USER_PROPERTY_NAMES = new Set([
  "pref_clip_order",
  "pref_transition_style",
  "pref_blurred_fill",
  "pref_stamps_enabled",
  "pref_auto_trim",
  "pref_trim_interval",
  "pref_highlight_mode",
  "pref_source_cleanup",
  "photo_auth_status",
]);

// Parameters owned by the relay; clients may not supply them inside event `params`.
const RESERVED_PARAM_NAMES = new Set(["session_id", "engagement_time_msec", "timestamp_micros"]);

const LIMITS = Object.freeze({
  maxBodyBytes: 16 * 1024,
  maxEvents: 25,
  maxParamsPerEvent: 25,
  maxStringLength: 100,
  maxUserPropertyLength: 36,
  maxEngagementMsec: 60 * 60 * 1000,
  // GA4 clamps events older than 72h; stay inside that window with a 1h safety margin.
  maxAgeMicros: 71 * 60 * 60 * 1_000_000,
  maxFutureSkewMicros: 5 * 60 * 1_000_000,
  rateLimitWindowMs: 60 * 1000,
  rateLimitMaxEvents: 120,
  rateLimitMaxTrackedInstances: 5000,
});

const PARAM_NAME_PATTERN = /^[A-Za-z][A-Za-z0-9_]{0,39}$/;
const APP_INSTANCE_ID_PATTERN = /^[A-Za-z0-9-]{16,64}$/;

class ValidationError extends Error {}

function fail(message) {
  throw new ValidationError(message);
}

function isPlainObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function validateParamValue(value) {
  if (typeof value === "string") {
    return value.slice(0, LIMITS.maxStringLength);
  }

  if (typeof value === "number" && Number.isFinite(value)) {
    return value;
  }

  if (typeof value === "boolean") {
    // Match the host app's Firebase encoding of booleans.
    return value ? "true" : "false";
  }

  return fail("invalid param value type");
}

function validateEvent(event, nowMicros) {
  if (!isPlainObject(event)) {
    fail("event must be an object");
  }

  if (!EVENT_NAMES.has(event.name)) {
    fail("unknown event name");
  }

  const timestampMicros = event.timestamp_micros;
  if (!Number.isSafeInteger(timestampMicros)) {
    fail("timestamp_micros must be an integer");
  }

  if (nowMicros - timestampMicros > LIMITS.maxAgeMicros) {
    fail("event too old");
  }

  if (timestampMicros - nowMicros > LIMITS.maxFutureSkewMicros) {
    fail("event in the future");
  }

  const engagement = event.engagement_time_msec;
  if (!Number.isSafeInteger(engagement) || engagement < 1 || engagement > LIMITS.maxEngagementMsec) {
    fail("invalid engagement_time_msec");
  }

  const rawParams = event.params === undefined ? {} : event.params;
  if (!isPlainObject(rawParams)) {
    fail("params must be an object");
  }

  const entries = Object.entries(rawParams);
  if (entries.length > LIMITS.maxParamsPerEvent) {
    fail("too many params");
  }

  const params = {};
  for (const [key, value] of entries) {
    if (!PARAM_NAME_PATTERN.test(key) || RESERVED_PARAM_NAMES.has(key)) {
      fail("invalid param name");
    }

    params[key] = validateParamValue(value);
  }

  return { name: event.name, timestampMicros, engagementMsec: engagement, params };
}

function validateUserProperties(raw) {
  if (raw === undefined) {
    return {};
  }

  if (!isPlainObject(raw)) {
    fail("user_properties must be an object");
  }

  const properties = {};
  for (const [name, value] of Object.entries(raw)) {
    if (!USER_PROPERTY_NAMES.has(name)) {
      fail("unknown user property");
    }

    if (value !== null && typeof value !== "string") {
      fail("invalid user property value");
    }

    properties[name] = value === null ? null : value.slice(0, LIMITS.maxUserPropertyLength);
  }

  return properties;
}

/**
 * Validates a decoded client request body. Throws `ValidationError` on any violation.
 *
 * Expected shape:
 * {
 *   app_instance_id: string,
 *   session_id: integer (seconds since epoch),
 *   events: [{ name, timestamp_micros, engagement_time_msec, params? }],
 *   user_properties?: { name: string | null }
 * }
 */
function validateRequestBody(body, nowMicros) {
  if (!isPlainObject(body)) {
    fail("body must be an object");
  }

  if (typeof body.app_instance_id !== "string" || !APP_INSTANCE_ID_PATTERN.test(body.app_instance_id)) {
    fail("invalid app_instance_id");
  }

  if (!Number.isSafeInteger(body.session_id) || body.session_id <= 0) {
    fail("invalid session_id");
  }

  if (!Array.isArray(body.events) || body.events.length === 0 || body.events.length > LIMITS.maxEvents) {
    fail("events must contain 1-25 items");
  }

  return {
    appInstanceId: body.app_instance_id,
    sessionId: body.session_id,
    events: body.events.map((event) => validateEvent(event, nowMicros)),
    userProperties: validateUserProperties(body.user_properties),
  };
}

/**
 * Creates a bounded in-memory sliding-window rate limiter keyed by `app_instance_id`.
 */
function createRateLimiter(options = {}) {
  const windowMs = options.windowMs ?? LIMITS.rateLimitWindowMs;
  const maxEvents = options.maxEvents ?? LIMITS.rateLimitMaxEvents;
  const maxTracked = options.maxTracked ?? LIMITS.rateLimitMaxTrackedInstances;
  const buckets = new Map();

  function pruneExpired(nowMs) {
    for (const [key, entry] of buckets.entries()) {
      if (nowMs - entry.windowStartMs >= windowMs) {
        buckets.delete(key);
      }
    }
  }

  return {
    allow(appInstanceId, eventCount, nowMs = Date.now()) {
      if (!Number.isSafeInteger(eventCount) || eventCount <= 0 || eventCount > maxEvents) {
        return false;
      }

      const existing = buckets.get(appInstanceId);
      if (existing && nowMs - existing.windowStartMs < windowMs) {
        if (existing.count + eventCount > maxEvents) {
          return false;
        }

        existing.count += eventCount;
        // Refresh insertion order for approximate LRU eviction.
        buckets.delete(appInstanceId);
        buckets.set(appInstanceId, existing);
        return true;
      }

      if (buckets.has(appInstanceId)) {
        buckets.delete(appInstanceId);
      } else if (buckets.size >= maxTracked) {
        pruneExpired(nowMs);
        while (buckets.size >= maxTracked) {
          const oldestKey = buckets.keys().next().value;
          if (oldestKey === undefined) {
            break;
          }

          buckets.delete(oldestKey);
        }
      }

      buckets.set(appInstanceId, { windowStartMs: nowMs, count: eventCount });
      return true;
    },

    size() {
      return buckets.size;
    },
  };
}

/**
 * Truncates an IP address before handing it to GA for coarse geolocation: IPv4 keeps /24 and
 * IPv6 keeps /48. Returns `undefined` when the input is not a valid IPv4 or IPv6 address.
 */
function truncateIp(ip) {
  if (typeof ip !== "string" || ip.length === 0) {
    return undefined;
  }

  const trimmed = ip.trim().replace(/^::ffff:/i, "");
  const v4 = trimmed.match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/);
  if (v4) {
    const octets = [Number(v4[1]), Number(v4[2]), Number(v4[3]), Number(v4[4])];
    if (octets.every((octet) => Number.isInteger(octet) && octet >= 0 && octet <= 255)) {
      return `${octets[0]}.${octets[1]}.${octets[2]}.0`;
    }

    return undefined;
  }

  if (!trimmed.includes(":")) {
    return undefined;
  }

  const doubleColonParts = trimmed.split("::");
  if (doubleColonParts.length > 2) {
    return undefined;
  }

  let groups;
  if (doubleColonParts.length === 2) {
    const head = doubleColonParts[0] === "" ? [] : doubleColonParts[0].split(":");
    const tail = doubleColonParts[1] === "" ? [] : doubleColonParts[1].split(":");
    const missing = 8 - (head.length + tail.length);
    if (missing < 1) {
      return undefined;
    }

    groups = [...head, ...Array(missing).fill("0"), ...tail];
  } else {
    groups = trimmed.split(":");
    if (groups.length !== 8) {
      return undefined;
    }
  }

  if (groups.length !== 8 || !groups.every((group) => /^[0-9a-f]{1,4}$/i.test(group))) {
    return undefined;
  }

  return `${groups[0].toLowerCase()}:${groups[1].toLowerCase()}:${groups[2].toLowerCase()}::`;
}

/** Builds the GA4 Measurement Protocol JSON body for a validated request. */
function buildMeasurementProtocolPayload(validated, truncatedIp) {
  const payload = {
    app_instance_id: validated.appInstanceId,
    events: validated.events.map((event) => ({
      name: event.name,
      timestamp_micros: event.timestampMicros,
      params: {
        ...event.params,
        session_id: validated.sessionId,
        engagement_time_msec: event.engagementMsec,
      },
    })),
  };

  const propertyEntries = Object.entries(validated.userProperties);
  if (propertyEntries.length > 0) {
    payload.user_properties = {};
    for (const [name, value] of propertyEntries) {
      payload.user_properties[name] = { value };
    }
  }

  if (truncatedIp) {
    payload.ip_override = truncatedIp;
  }

  return payload;
}

module.exports = {
  EVENT_NAMES,
  USER_PROPERTY_NAMES,
  RESERVED_PARAM_NAMES,
  LIMITS,
  ValidationError,
  validateRequestBody,
  createRateLimiter,
  truncateIp,
  buildMeasurementProtocolPayload,
};
