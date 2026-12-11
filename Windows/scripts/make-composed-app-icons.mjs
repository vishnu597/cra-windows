// Draws the pictures of Settings ▸ General ▸ App icon's composed icons on Windows (CraCore's AppIconComposition, the
// Mac's #1399): every mark on every background that has no picture in resources/app-icons, 512 px on Apple's icon grid
// as the Mac's flat pictures are (scripts/make-app-icons.swift: the tile is 824 of 1024 px, centred). The Mac draws
// these from Icon Composer icons with actool, which Windows has no counterpart of, so the marks are drawn here the way
// make-app-icons.swift draws Segments, Mono and Violet from brand/*.svg, and the backgrounds are the fills
// scripts/make-layered-app-icons.py gives them. Original is Gilad's colours on Segments' ribbons. The pictures are
// committed in Windows/Resources/app-icons; Windows/scripts/build.ps1 puts them beside the Mac's in app-icons.
//   node Windows/scripts/make-composed-app-icons.mjs
import { createRequire } from "node:module";
import { mkdirSync, readFileSync, existsSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

// Through require, which finds a Playwright installed globally (NODE_PATH) as well as a local one.
const { chromium } = createRequire(import.meta.url)("playwright");
const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const out = join(root, "Windows", "Resources", "app-icons");
const brand = (name) => readFileSync(join(root, "brand", `${name}.svg`), "utf8");

const marks = ["segments", "original", "mono", "violet"];
const backgrounds = ["sand", "silver", "midnight", "blue", "violet", "forest", "amber", "coral"];
// AppIconComposition's ids: the five that shipped keep theirs, every other pair is <mark>-<background>.
const named = { "segments sand": "segments", "original silver": "original", "segments midnight": "midnight",
                "mono blue": "mono", "violet violet": "violet" };
const iconID = (mark, background) => named[`${mark} ${background}`] ?? `${mark}-${background}`;
const light = new Set(["sand", "silver"]);

// scripts/make-layered-app-icons.py's fills: the first colour at the top, Blue's from the top left.
const fills = {
  sand: ["#f2e3c4", "#e8d3aa"], silver: ["#b8b8b8", "#cbcbcb"], midnight: ["#2c2e36", "#16171b"],
  blue: ["#5a84f8", "#2f58d8", "diagonal"], violet: ["#100146", "#100146"], forest: ["#2f8a5f", "#1d5c41"],
  amber: ["#ffbf4d", "#f28c28"], coral: ["#ff7d6e", "#e2483d"],
};

const segments = brand("cra-segments-icon");
const shadow = segments.match(/<g opacity="\.18".*?<\/g>/)[0];
const edge = [...segments.matchAll(/<path [^>]*stroke="#fff" stroke-width="19"[^>]*\/>/g)].map((m) => m[0]).join("");
const ribbons = [...segments.matchAll(/<path [^>]*stroke-width="12"[^>]*\/>/g)].map((m) => m[0]).join("");
const monoRibbons = brand("cra-segments-mono").replace(/^<svg[^>]*>/, "").replace("</svg>", "");
// Segments' ribbons in its file's order (yellow, green, coral, blue: bottom, lower left, upper left, top).
const recolour = (pairs) => pairs.reduce((s, [from, to]) => s.replaceAll(from, to), ribbons);
const marksSVG = {
  segments: () => shadow + edge + `<g style="isolation:isolate">${ribbons}</g>`,
  // Gilad's Original (resources/AppIcon-Original.icon): pink top, red upper left, blue lower left, indigo bottom, in
  // translucent glass, so the ribbons show through each other rather than multiply.
  original: () => shadow + edge + `<g style="isolation:isolate">` + recolour([["#f6c34a", "#1a007f"], ["#4fbe7e", "#002dc8"],
    ["#f0574f", "#ff536a"], ["#3f6df5", "#ff9396"]]).replaceAll("mix-blend-mode:multiply", "mix-blend-mode:normal")
    .replaceAll('opacity=".92"', 'opacity=".88"') + "</g>",
  // The C in one colour without its border, its shadow from the 12-wide ribbons; near black on the pale tiles.
  mono: (background) => shadow.replaceAll('stroke-width="19"', 'stroke-width="12"')
    + monoRibbons.replaceAll("currentColor", light.has(background) ? "#1b1c20" : "#fff"),
  // Arc's family of violets; the border is the #220a7e rim round Arc's mark on Arc's tile only.
  violet: (background) => shadow + (background === "violet" ? edge.replaceAll('stroke="#fff"', 'stroke="#220a7e"') : edge)
    + `<g style="isolation:isolate">` + recolour([["#f6c34a", "#f3b985"], ["#4fbe7e", "#e438a7"], ["#f0574f", "#c33bd1"],
      ["#3f6df5", "#7b5cff"]]) + "</g>",
};

function svg(mark, background) {
  const [top, bottom, diagonal] = fills[background];
  const ends = diagonal ? 'x1="0" y1="0" x2="1" y2="1"' : 'x1="0" y1="0" x2="0" y2="1"';
  // 64 units of tile in 64 / (824 / 1024) of canvas, centred.
  const canvas = 64 * 1024 / 824, margin = (canvas - 64) / 2;
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${-margin} ${-margin} ${canvas} ${canvas}" style="display:block;width:100vw;height:100vw">`
    + `<defs><linearGradient id="t" ${ends}><stop offset="0" stop-color="${top}"/><stop offset="1" stop-color="${bottom}"/></linearGradient></defs>`
    + `<rect width="64" height="64" rx="14.3" fill="url(#t)"/><g transform="translate(3.84 3.84) scale(0.88)">`
    + marksSVG[mark](background) + "</g></svg>";
}

mkdirSync(out, { recursive: true });
const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 512, height: 512 }, deviceScaleFactor: 1 });
for (const mark of marks) {
  for (const background of backgrounds) {
    const id = iconID(mark, background);
    // Pictures the Mac ships (the five that came before the split) are its own.
    if (existsSync(join(root, "resources", "app-icons", `${id}.png`))) continue;
    await page.setContent(`<!doctype html><html><body style="margin:0;background:transparent;overflow:hidden">${svg(mark, background)}</body></html>`);
    const file = join(out, `${id}.png`);
    writeFileSync(file, await page.screenshot({ omitBackground: true, clip: { x: 0, y: 0, width: 512, height: 512 } }));
    console.log(`wrote ${file}`);
  }
}
await browser.close();
