// v4.8: the screens a player goes through, on the web build: a new game by keys and by fingers (every
// step of the title says which one it is: window.__exolens.detail), the settings, then the terminal, the
// map and the help of the world it lands in. Part of tools/smoke_test.mjs (alone with --ui-only).
import path from "node:path";

const PHONE = { userAgent: "Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36",   // (finger-sized, the touch controls from the start)
  viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true };
const DESK = { viewport: { width: 1280, height: 720 } };

export async function uiChecks(browser, { run, game, outDir, waitScene }) {
  const shot = (page, name) => page.screenshot({ path: path.join(outDir, `${name}.png`) });
  const title = `${game}&skip_intro=1`;

  // a new player at a computer: Enter means the next step on every page
  await run(browser, "ui-desktop-title", title, "title", "", { settle: 1500, context: DESK }, async (page) => {
    for (const key of ["ArrowDown", "ArrowDown", "Enter"]) {   // 설정 by the arrows: Enter is that button's
      await page.keyboard.press(key);
      await page.waitForTimeout(400);
    }
    await shot(page, "ui-desktop-title-settings");
    if (await page.evaluate(() => window.__exolens.detail) === "mode") throw new Error("Enter on 설정 began a new game");
    await page.keyboard.press("Escape");
    await page.waitForTimeout(400);
    await page.keyboard.press("ArrowUp");   // back to 새로 시작
    for (const step of ["mode", "role", "planet"]) {
      await page.keyboard.press("Enter");
      await waitScene(page, "title", step, 15000);
      await page.waitForTimeout(500);
      await shot(page, `ui-desktop-title-${step}`);
    }
    await page.keyboard.press("Escape");   // one step back, and on again
    await waitScene(page, "title", "role", 15000);
    await page.keyboard.press("Enter");
    await waitScene(page, "title", "planet", 15000);
    await page.keyboard.press("Enter");
    await waitScene(page, "world", "", 240000);
    await page.waitForTimeout(5000);
    await shot(page, "ui-desktop-first-minute");
    await menus(page, "ui-desktop", waitScene, shot);
  });

  // a new player on a phone: only fingers, on the page's big button at the bottom
  await run(browser, "ui-phone-title", title, "title", "", { settle: 1500, context: PHONE }, async (page) => {
    await page.touchscreen.tap(195, 728);   // 새로 시작
    for (const step of ["mode", "role", "planet"]) {
      await waitScene(page, "title", step, 15000);
      await page.waitForTimeout(500);
      await shot(page, `ui-phone-title-${step}`);
      await page.touchscreen.tap(275, 808);   // 다음, at last 출발
    }
    await waitScene(page, "world", "", 240000);
    await page.waitForTimeout(5000);
    await shot(page, "ui-phone-first-minute");
    await page.touchscreen.tap(117, 464);   // a finger on the view: the touch controls stay
    await page.waitForTimeout(800);
    await shot(page, "ui-phone-touch");
    await menus(page, "ui-phone", waitScene, shot);   // (a keyboard is there in the browser: the same screens)
  });
}

/** The terminal, the map (2× and back) and the help open and close. */
async function menus(page, name, waitScene, shot) {
  await page.keyboard.press("t");
  await waitScene(page, "terminal", "", 30000);
  await page.waitForTimeout(900);
  await shot(page, `${name}-terminal`);
  await page.keyboard.press("Escape");
  await page.waitForTimeout(500);
  await page.keyboard.press("m");
  await waitScene(page, "map", "open", 30000);
  await page.waitForTimeout(900);
  await shot(page, `${name}-map`);
  await page.keyboard.press("m");
  await waitScene(page, "map", "closed", 10000);
  await page.keyboard.press("h");
  await waitScene(page, "help", "open", 10000);
  await page.waitForTimeout(700);
  await shot(page, `${name}-help`);
  await page.keyboard.press("Escape");
  await waitScene(page, "help", "closed", 10000);
}
