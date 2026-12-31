import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import AxeBuilder from "@axe-core/playwright";
import { expect, test as base } from "@playwright/test";

const dist = join(dirname(fileURLToPath(import.meta.url)), "../dist");
const cut = JSON.parse(readFileSync(join(dist, "../cut/cut.json")));

// Every test also fails on an error in the console, on a script error and on a request to another server.
const test = base.extend({
  complaints: async ({}, use) => use([]),
  page: async ({ page, baseURL, complaints }, use) => {
    const elsewhere = [];
    page.on("console", (message) => ["error", "warning"].includes(message.type()) && complaints.push(message.text()));
    page.on("pageerror", (error) => complaints.push(String(error)));
    page.on("request", (request) => new URL(request.url()).origin === baseURL || elsewhere.push(request.url()));
    await use(page);
    expect(complaints).toEqual([]);
    expect(elsewhere).toEqual([]);
  },
});

const verdict = (page) => page.locator("#verdict");
const shows = (page, state) => expect(verdict(page)).toHaveAttribute("data-state", state);
const lever = (page) => page.locator("#forward");
const locked = (page) => expect(lever(page)).toHaveAttribute("aria-disabled", "true");
const free = (page) => expect(lever(page)).toHaveAttribute("aria-disabled", "false");
const preset = (page, number) => page.locator(`[data-preset="${number}"]`);

async function open(page) {
  await page.goto("/");
  await shows(page, "equal");
}

async function sideways(page) {
  return page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
}

test("opens with a proof that is equal, and the lever is free", async ({ page }) => {
  await open(page);
  await expect(page.locator("#result")).toContainText(/Nobody's answer changes Proved here in [\d.]+ m?s: [\d,]+ paths through the old method, [\d,]+ through the new rules/);
  await expect(page.locator("#who")).toBeHidden();
  await expect(page.locator(".part.apart")).toHaveCount(0);
  await free(page);
  await expect(page.locator("#receipt")).toContainText(/replays with plain numbers/);
  expect(await sideways(page)).toBe(0);
});

for (const { number, carrier } of cut.presets) {
  test(`planted mistake ${number} locks the lever and shows who`, async ({ page }) => {
    await open(page);
    await preset(page, number).click();
    await shows(page, "apart");
    await expect(preset(page, number)).toHaveAttribute("aria-pressed", "true");
    await locked(page);
    await expect(page.locator(`[name=carrier][value=${carrier}]`)).toBeChecked();
    const answers = await page.locator(".stamp").allInnerTexts();
    expect(answers).toHaveLength(2);
    expect(answers[0].split("\n").slice(1).join()).not.toBe(answers[1].split("\n").slice(1).join());
    await expect(page.locator(".part.apart")).not.toHaveCount(0);
    await expect(page.locator(".after .hit:visible, .before .hit:visible")).toHaveCount(2);
    await expect(page.locator("#traffic-tells")).toContainText("4,741 invented requests went to both sides just now");
    expect(await sideways(page)).toBe(0);
    await page.locator("#reset").click();
    await shows(page, "equal");
    await free(page);
    await expect(page.locator("#who")).toBeHidden();
  });
}

test("one dollar more, and exactly one amount is answered differently", async ({ page }) => {
  await open(page);
  await page.locator("#r-velloway-6-0-n").fill("5,000,001");
  await page.keyboard.press("Enter");
  await shows(page, "apart");
  await locked(page);
  await expect(page.locator("#who")).toContainText("$5,000,001");
  await expect(page.locator("#who .stamp.first")).toContainText(/decline/i);
  await expect(page.locator("#who .stamp.second")).toContainText(/accept/i);
  await expect(page.locator(".part.apart")).toContainText("$5,000,001");
  await page.locator("#r-velloway-6-0-less").click();
  await shows(page, "equal");
  await free(page);
});

test("the comparison itself can be changed", async ({ page }) => {
  await open(page);
  await page.locator("#r-velloway-6-0-op").selectOption("at_least");
  await shows(page, "apart");
  await expect(preset(page, 5)).toHaveAttribute("aria-pressed", "true"); // the same change by hand
  await expect(page.locator("#who")).toContainText("A no without a word");
});

test("a class code that is dropped and put back is the same rulebook again", async ({ page }) => {
  await open(page);
  const receipt = page.locator("#receipt");
  const id = async () => (await receipt.textContent()).match(/[0-9a-f]{64}/)[0];
  const before = await id();
  const chip = page.locator("#r-velloway-5-0-541110");
  await chip.click();
  await shows(page, "apart");
  await expect(chip).toHaveAttribute("aria-pressed", "false");
  await expect(page.locator("#who")).toContainText("law office");
  await expect(page.locator("#who")).toContainText("turned away");
  expect(await id()).not.toBe(before);
  await chip.click();
  await shows(page, "equal");
  expect(await id()).toBe(before);
});

test("what is no limit is refused in words, and the proof stands", async ({ page }) => {
  await open(page);
  await page.locator("#r-velloway-6-0-n").fill("a lot");
  await page.keyboard.press("Enter");
  await expect(page.locator("#problem")).toContainText("whole number");
  await expect(page.locator("#r-velloway-6-0-n")).toHaveValue("5,000,000");
  await shows(page, "equal");
});

test("the lever goes forward step by step, and back at any time", async ({ page }) => {
  await open(page);
  const moved = page.locator("#moved");
  await lever(page).click();
  await expect(moved).toHaveText("The lever is at shadow.");
  await locked(page); // too few requests yet
  await expect(page.locator("#tally")).toContainText("requests compared");
  await free(page);
  await lever(page).click();
  await expect(moved).toHaveText("The lever is at canary.");
  await preset(page, 5).click();
  await shows(page, "apart");
  await locked(page);
  await lever(page).click({ force: true });
  await expect(moved).toHaveText("The lever is at canary."); // a locked lever does not move
  await page.locator("#back").click();
  await expect(moved).toHaveText("The lever is at shadow.");
  await page.locator("#reset").click();
  await shows(page, "equal");
  await free(page);
  await lever(page).click();
  await lever(page).click();
  await expect(moved).toHaveText("The lever is at service.");
  for (const state of ["canary", "shadow", "legacy"]) {
    await page.locator("#back").click();
    await expect(moved).toHaveText(`The lever is at ${state}.`);
  }
  await expect(page.locator("#back")).toHaveAttribute("aria-disabled", "true");
});

test("everything works with the keyboard alone", async ({ page, browserName }) => {
  await open(page);
  // Safari takes Option with Tab to reach links and buttons.
  const tab = browserName === "webkit" ? "Alt+Tab" : "Tab";
  const reach = async (id) => {
    for (let i = 0; i < 120; i++) {
      await page.keyboard.press(tab);
      if (await page.evaluate((wanted) => document.activeElement?.matches(wanted), id)) return;
    }
    throw new Error(`${id} was not reached`);
  };
  await reach('[data-preset="5"]');
  await page.keyboard.press("Enter");
  await shows(page, "apart");
  await reach("#reset");
  await page.keyboard.press("Enter");
  await shows(page, "equal");
  await reach("#forward");
  await page.keyboard.press("Space");
  await expect(page.locator("#moved")).toHaveText("The lever is at shadow.");
  await expect(lever(page)).toBeFocused();
  await reach("#r-velloway-6-0-n");
  await page.keyboard.press("ArrowUp");
  await shows(page, "apart");
  await expect(page.locator("#r-velloway-6-0-n")).toBeFocused();
  await expect(page.locator("#r-velloway-6-0-n")).toHaveValue("5,000,001");
});

test("the result stays in view", async ({ page }) => {
  await open(page);
  await page.locator("#r-velloway-6-0-more").scrollIntoViewIfNeeded();
  await page.locator("#r-velloway-6-0-more").click();
  await shows(page, "apart");
  await expect(page.locator("#headline")).toBeInViewport();
  await page.locator("#to-form").click();
  await expect(page.locator("#who h3")).toBeInViewport();
  await expect(page.locator("#who")).toBeFocused();
});

test("works without a network once it has loaded", async ({ page, context }) => {
  await open(page);
  await context.setOffline(true);
  await preset(page, 12).click();
  await shows(page, "apart");
  await page.locator("#reset").click();
  await shows(page, "equal");
  await lever(page).click();
  await expect(page.locator("#tally")).toContainText("requests compared");
});

test("without WebAssembly it can be read and says what to do", async ({ page }) => {
  await page.addInitScript(() => delete globalThis.WebAssembly);
  await page.goto("/");
  await shows(page, "stopped");
  await expect(page.locator("#result")).toContainText("Open the page in another browser");
  await expect(page.locator(".before code").first()).toContainText("def velloway(facts)");
  await expect(page.locator("#r-velloway-6-0-n")).toBeDisabled();
  await page.locator("[name=carrier][value=larkmoor]").check();
  await expect(page.locator(".before code").filter({ hasText: "def larkmoor(facts)" }).first()).toBeVisible();
  await locked(page);
});

test("without scripts it can be read", async ({ browser, baseURL }) => {
  const context = await browser.newContext({ javaScriptEnabled: false, baseURL });
  const page = await context.newPage();
  await page.goto("/");
  await expect(page.locator("#result")).toContainText("It needs JavaScript");
  await expect(page.locator(".after .rule").first()).toBeVisible();
  await context.close();
});

test("a proof that runs too long is stopped and says so", async ({ page }) => {
  await page.route("/", async (route) => {
    const response = await route.fetch();
    await route.fulfill({ response, body: (await response.text()).replace(/data-limit="\d+"/, 'data-limit="5"') });
  });
  await page.goto("/");
  await shows(page, "stopped");
  await expect(page.locator("#result")).toContainText("so it was stopped. No proof, no move.");
  await locked(page);
  const headline = await page.evaluate(() => (document.getElementById("again").click(), document.getElementById("headline").textContent));
  expect(headline).toBe("Proving");
  await shows(page, "stopped");
});

test("a server that does not name the packing gets the unpacked file asked", async ({ page }) => {
  const packed = readdirSync(dist).find((name) => name.endsWith(".br.wasm"));
  await page.route(`**/${packed}`, (route) => route.fulfill({ body: readFileSync(join(dist, packed)), contentType: "application/wasm" }));
  const raw = page.waitForRequest(`**/${packed.replace(".br", "")}`);
  await open(page);
  await raw;
});

test("when Ruby does not arrive, the page says so and can try again", async ({ page, complaints }) => {
  await page.route("**/*.wasm", (route) => route.abort());
  await page.goto("/");
  await shows(page, "stopped");
  await expect(page.locator("#headline")).toHaveText("Ruby did not start");
  await locked(page);
  complaints.length = 0; // the browser itself reports the request that failed
  await page.unroute("**/*.wasm");
  await page.locator("#again").click();
  await shows(page, "equal");
});

test("with reduced motion nothing moves by itself", async ({ page }) => {
  await page.emulateMedia({ reducedMotion: "reduce" });
  await open(page);
  await preset(page, 5).click();
  await shows(page, "apart");
  expect(await page.evaluate(() => document.getAnimations().length)).toBe(0);
  const slips = () => page.evaluate(() => [...document.querySelectorAll(".scene .slip")].map((slip) => slip.outerHTML).join());
  const before = await slips();
  await page.waitForTimeout(600);
  expect(await slips()).toBe(before);
});

test("no known fault for screen readers, contrast included", async ({ page }) => {
  const faults = async () => (await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"]).analyze()).violations.map(({ id, nodes }) => `${id}: ${nodes.map((node) => node.target).slice(0, 5).join(" ")}`);
  await page.emulateMedia({ reducedMotion: "reduce" });
  await open(page);
  expect(await faults()).toEqual([]);
  await preset(page, 6).click();
  await shows(page, "apart");
  expect(await faults()).toEqual([]);
});
