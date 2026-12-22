// Where the game canvas goes on the screen (web/src/viewport.ts): node --test tools/web/viewport.test.mjs
import assert from "node:assert/strict";
import { test } from "node:test";
import { canvasScale, fitBox } from "../../web/src/viewport.ts";

const NONE = { top: 0, right: 0, bottom: 0, left: 0 };
const PHONE = { top: 62, right: 0, bottom: 34, left: 0 };

test("the safe area of a window", () => {
  assert.deepEqual(fitBox({ innerW: 1280, innerH: 720, largeH: 720, insets: NONE, standalone: false }), { left: 0, top: 0, w: 1280, h: 720 });
  assert.deepEqual(fitBox({ innerW: 440, innerH: 956, largeH: 956, insets: PHONE, standalone: true }), { left: 0, top: 62, w: 440, h: 860 });
  assert.deepEqual(fitBox({ innerW: 956, innerH: 440, largeH: 440, insets: { top: 0, right: 62, bottom: 21, left: 62 }, standalone: true }), { left: 62, top: 0, w: 832, h: 419 });
});

// The player's screenshot (v4.8.1, a 440 x 956 iPhone, home-screen app): the page began under the status
// bar and ended 62 points above the bottom of the screen.
test("an iPhone app whose window is told too short by the status bar's height covers the whole screen", () => {
  assert.deepEqual(fitBox({ innerW: 440, innerH: 894, largeH: 956, insets: PHONE, standalone: true }), { left: 0, top: 62, w: 440, h: 860 });
  // ... even before the browser tells the insets: what is missing is the status bar
  assert.deepEqual(fitBox({ innerW: 440, innerH: 894, largeH: 956, insets: NONE, standalone: true }), { left: 0, top: 62, w: 440, h: 894 });
});

test("a browser's own bars are not the app's to cover", () => {
  assert.deepEqual(fitBox({ innerW: 440, innerH: 780, largeH: 860, insets: NONE, standalone: false }), { left: 0, top: 0, w: 440, h: 780 });
  // an on-screen keyboard or a split view in an installed app
  assert.deepEqual(fitBox({ innerW: 440, innerH: 520, largeH: 956, insets: NONE, standalone: true }), { left: 0, top: 0, w: 440, h: 520 });
});

test("a rounded height is not a status bar", () => {
  assert.deepEqual(fitBox({ innerW: 1536, innerH: 805, largeH: 806, insets: NONE, standalone: true }), { left: 0, top: 0, w: 1536, h: 805 });
});

test("a canvas is never empty, and a phone's never finer than 2 pixels a point", () => {
  assert.deepEqual(fitBox({ innerW: 0, innerH: 0, largeH: 0, insets: PHONE, standalone: true }), { left: 0, top: 62, w: 1, h: 1 });
  assert.equal(canvasScale(3, true), 2);
  assert.equal(canvasScale(3, false), 3);
  assert.equal(canvasScale(0, false), 1);
});
