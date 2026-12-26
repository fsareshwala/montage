"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const {
  EVENT_NAMES,
  USER_PROPERTY_NAMES,
  ValidationError,
  validateRequestBody,
  createRateLimiter,
  truncateIp,
  buildMeasurementProtocolPayload,
} = require("./relay");

const NOW = 1_800_000_000_000_000;

function body(overrides = {}) {
  return {
    app_instance_id: "0123456789ABCDEF0123456789ABCDEF",
    session_id: 1_800_000_000,
    events: [
      {
        name: "share_sheet_opened",
        timestamp_micros: NOW - 1_000_000,
        engagement_time_msec: 1500,
        params: { origin: "share_extension", clip_count: 3, auto_trim_active: true },
      },
    ],
    user_properties: { pref_auto_trim: "true" },
    ...overrides,
  };
}

test("allowlists exclude spike-only probe event and cover all production events and properties", () => {
  assert.equal(EVENT_NAMES.has("relay_probe"), false);
  assert.equal(EVENT_NAMES.size, 29);
  assert.equal(USER_PROPERTY_NAMES.size, 9);
});

test("accepts a well-formed request and builds an MP payload", () => {
  const validated = validateRequestBody(body(), NOW);
  const payload = buildMeasurementProtocolPayload(validated, "203.0.113.0");

  assert.equal(payload.app_instance_id, "0123456789ABCDEF0123456789ABCDEF");
  assert.equal(payload.ip_override, "203.0.113.0");
  assert.deepEqual(payload.user_properties, { pref_auto_trim: { value: "true" } });
  assert.deepEqual(payload.events[0], {
    name: "share_sheet_opened",
    timestamp_micros: NOW - 1_000_000,
    params: {
      origin: "share_extension",
      clip_count: 3,
      auto_trim_active: "true",
      session_id: 1_800_000_000,
      engagement_time_msec: 1500,
    },
  });
});

test("accepts null user property values and truncates long strings", () => {
  const longString = "a".repeat(150);
  const longProp = "b".repeat(50);
  const validated = validateRequestBody(
    body({
      events: [
        {
          name: "about_action_tapped",
          timestamp_micros: NOW - 1_000_000,
          engagement_time_msec: 500,
          params: { action: longString },
        },
      ],
      user_properties: {
        pref_clip_order: null,
        pref_transition_style: longProp,
      },
    }),
    NOW
  );
  const payload = buildMeasurementProtocolPayload(validated, undefined);
  assert.equal(payload.ip_override, undefined);
  assert.equal(payload.events[0].params.action.length, 100);
  assert.deepEqual(payload.user_properties, {
    pref_clip_order: { value: null },
    pref_transition_style: { value: "b".repeat(36) },
  });
});

test("rejects unknown events, reserved params, bad ids, and oversized batches", () => {
  const tooManyEvents = Array.from({ length: 26 }, () => body().events[0]);
  const tooManyParams = Object.fromEntries(
    Array.from({ length: 26 }, (_, idx) => [`param_${idx}`, idx])
  );
  const cases = [
    null,
    [],
    body({ events: [{ ...body().events[0], name: "purchase" }] }),
    body({ events: [{ ...body().events[0], name: "relay_probe" }] }),
    body({ events: [{ ...body().events[0], params: { session_id: 1 } }] }),
    body({ events: [{ ...body().events[0], params: { engagement_time_msec: 50 } }] }),
    body({ events: [{ ...body().events[0], params: { timestamp_micros: NOW } }] }),
    body({ events: [{ ...body().events[0], params: tooManyParams }] }),
    body({ app_instance_id: "x" }),
    body({ session_id: 0 }),
    body({ session_id: -10 }),
    body({ events: [] }),
    body({ events: tooManyEvents }),
    body({ user_properties: { email: "a@b.c" } }),
    body({ user_properties: { pref_auto_trim: 123 } }),
    body({ events: [{ ...body().events[0], params: { nested: { a: 1 } } }] }),
    body({ events: [{ ...body().events[0], params: { finite: Infinity } }] }),
  ];

  for (const candidate of cases) {
    assert.throws(() => validateRequestBody(candidate, NOW), ValidationError);
  }
});

test("rejects events outside the 71h window or in the future", () => {
  const old = body({ events: [{ ...body().events[0], timestamp_micros: NOW - 72 * 3600 * 1e6 }] });
  const future = body({ events: [{ ...body().events[0], timestamp_micros: NOW + 10 * 60 * 1e6 }] });

  assert.throws(() => validateRequestBody(old, NOW), ValidationError);
  assert.throws(() => validateRequestBody(future, NOW), ValidationError);
});

test("rejects missing or out-of-range engagement time", () => {
  const zero = body({ events: [{ ...body().events[0], engagement_time_msec: 0 }] });
  const tooHigh = body({ events: [{ ...body().events[0], engagement_time_msec: 3_600_001 }] });
  assert.throws(() => validateRequestBody(zero, NOW), ValidationError);
  assert.throws(() => validateRequestBody(tooHigh, NOW), ValidationError);
});

test("rate limiter enforces per-instance ceiling, window expiry, and maxTracked eviction", () => {
  const limiter = createRateLimiter({ windowMs: 1000, maxEvents: 10, maxTracked: 2 });

  assert.equal(limiter.allow("inst-a", 6, 100), true);
  assert.equal(limiter.allow("inst-a", 4, 200), true);
  assert.equal(limiter.allow("inst-a", 1, 300), false);
  assert.equal(limiter.allow("inst-a", 5, 1200), true);

  assert.equal(limiter.allow("inst-b", 2, 1250), true);
  assert.equal(limiter.allow("inst-c", 2, 1300), true);
  assert.equal(limiter.size(), 2);
});

test("truncates IPv4, IPv4-mapped IPv6, full IPv6, and :: compressed IPv6 and rejects invalid octets", () => {
  assert.equal(truncateIp("198.51.100.77"), "198.51.100.0");
  assert.equal(truncateIp("::ffff:198.51.100.77"), "198.51.100.0");
  assert.equal(truncateIp("256.51.100.77"), undefined);
  assert.equal(truncateIp("2001:db8:85a3:8d3:1319:8a2e:370:7348"), "2001:db8:85a3::");
  assert.equal(truncateIp("2001:DB8::1"), "2001:db8:0::");
  assert.equal(truncateIp("::1"), "0:0:0::");
  assert.equal(truncateIp("fe80::"), "fe80:0:0::");
  assert.equal(truncateIp("2001::1::2"), undefined);
  assert.equal(truncateIp("2001:db8:1:2:3:4:5:6:7"), undefined);
  assert.equal(truncateIp("not an ip"), undefined);
  assert.equal(truncateIp(undefined), undefined);
});
