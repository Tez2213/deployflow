// Unit tests run in the CodeBuild "BuildAndTest" stage: `npm test`
import { test } from "node:test";
import assert from "node:assert/strict";
import { formatDuration, percent, shortSha, statusTone, timeAgo } from "../src/lib/format.ts";

test("shortSha trims to 7 chars", () => {
  assert.equal(shortSha("a1b2c3d4e5f6"), "a1b2c3d");
  assert.equal(shortSha(null), "—");
});

test("formatDuration", () => {
  assert.equal(formatDuration(42), "42s");
  assert.equal(formatDuration(125), "2m 5s");
  assert.equal(formatDuration(3720), "1h 2m");
  assert.equal(formatDuration(null), "—");
});

test("timeAgo", () => {
  const now = new Date("2026-12-13T10:00:00Z");
  assert.equal(timeAgo("2026-12-13T09:59:30Z", now), "30s ago");
  assert.equal(timeAgo("2026-12-13T09:00:00Z", now), "1h ago");
  assert.equal(timeAgo("2026-12-11T10:00:00Z", now), "2d ago");
});

test("statusTone maps AWS statuses", () => {
  assert.equal(statusTone("Succeeded"), "ok");
  assert.equal(statusTone("FAILED"), "bad");
  assert.equal(statusTone("InProgress"), "run");
  assert.equal(statusTone("ROLLED_BACK"), "wait");
  assert.equal(statusTone("WAITING_APPROVAL"), "wait");
  assert.equal(statusTone("SKIPPED"), "idle");
  assert.equal(statusTone(undefined), "idle");
});

test("percent averages availability samples", () => {
  assert.equal(percent([1, 1, 1]), "100%");
  assert.equal(percent([1, 0]), "50.0%");
  assert.equal(percent([]), "—");
});
