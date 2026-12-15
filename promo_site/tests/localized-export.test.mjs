import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../out");
const routes = ["", "ai-api", "testing", "feedback", "manual", "privacy", "account-deletion"];
for (const route of routes) {
  test(`exported language, metadata and links: /${route}`, () => {
    const ko = fs.readFileSync(path.join(root, route, "index.html"), "utf8");
    const en = fs.readFileSync(path.join(root, "en", route, "index.html"), "utf8");
    assert.match(ko, /<html lang="ko"/);
    assert.match(en, /<html lang="en"/);
    const suffix = route ? `${route}/` : "";
    assert.match(en, new RegExp(`<link rel="canonical" href="https://memorizeme-app.netlify.app/en/${suffix}"`));
    assert.match(en, /hrefLang="ko"|hreflang="ko"/i);
    assert.match(en, /hrefLang="en"|hreflang="en"/i);
    assert.match(ko, /class="language-switcher"/);
    assert.match(en, /class="language-switcher"/);
    // 검색엔진과 스크립트를 끈 브라우저도 영어 본문을 읽을 수 있어야 합니다.
    const visibleEnglish = en.replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, "").replace(/<[^>]+>/g, "").replaceAll("한국어", "");
    assert.doesNotMatch(visibleEnglish, /[가-힣]/);
    for (const anchor of en.matchAll(/<a\b([^>]+)>/g)) {
      if (/lang="ko"/.test(anchor[1])) continue;
      const href = /href="([^"]+)"/.exec(anchor[1])?.[1];
      if (href && /^\/(?:$|(?:ai-api|testing|feedback|manual|privacy|account-deletion)(?:\/|#|$))/.test(href)) assert.fail(`Korean navigation link in English page: ${href}`);
    }
  });
}
test("sitemap includes both languages and excludes administrative pages", () => {
  const xml = fs.readFileSync(path.join(root, "sitemap.xml"), "utf8");
  assert.equal((xml.match(/<loc>/g) || []).length, 14);
  assert.doesNotMatch(xml, /admin|infographic/);
  assert.match(fs.readFileSync(path.join(root, "admin/index.html"), "utf8"), /noindex/);
});
test("search ownership verification survives export", () => {
  for (const file of ["googled54b2709f92cad6c.html", "naver91d31f0a45ac7db04bd1d7354a2d1ace.html"]) {
    assert.match(fs.readFileSync(path.join(root, file), "utf8"), new RegExp(file.replaceAll(".", "\\.")));
  }
  assert.match(fs.readFileSync(path.join(root, "robots.txt"), "utf8"), /Sitemap: https:\/\/memorizeme-app.netlify.app\/sitemap.xml/);
});

