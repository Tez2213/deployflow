// Post-build smoke test: run after `next build` to make sure the static export is complete.
import { test } from "node:test";
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";

const out = new URL("../out/", import.meta.url);

test("static export produced the pages", () => {
  for (const page of ["index.html", "dashboard/index.html", "404.html", "env.json"]) {
    assert.ok(existsSync(new URL(page, out)), `missing out/${page}`);
  }
});

test("home page contains the product name", () => {
  const html = readFileSync(new URL("index.html", out), "utf8");
  assert.match(html, /DeployFlow/);
});
