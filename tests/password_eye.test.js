// Password boxes have an eye button that shows or hides the password (EN/ES labels, cache bumped).
const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs");
const app = fs.readFileSync(__dirname + "/../app/app.js", "utf8");
const i18n = fs.readFileSync(__dirname + "/../app/i18n.js", "utf8");
const css = fs.readFileSync(__dirname + "/../app/app.css", "utf8");

test("every password field gets an eye button that is not a submit button", () => {
  assert.match(app, /type === "password"[\s\S]{0,200}<button type="button" class="pw-eye" data-act="pweye"/);
});
test("the eye switches the box between password and text and updates its label", () => {
  assert.match(app, /if \(a === "pweye"\) \{ togglePw\(el\); return; \}/);
  assert.match(app, /inp\.type = show \? "text" : "password"/);
  assert.match(app, /aria-pressed/);
});
test("labels exist in English and Spanish", () => {
  for (const k of ["show_password", "hide_password"]) assert.strictEqual((i18n.match(new RegExp(k + ":", "g")) || []).length, 2, k);
});
test("the eye sits inside the box", () => {
  assert.match(css, /\.pw-eye\{position:absolute/);
  assert.match(css, /\.pw-wrap input\{width:100%;padding-right:48px\}/);
});
