import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import ts from "typescript";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const target = path.join(root, "app/en/_generated");
const dictionary = JSON.parse(fs.readFileSync(path.join(root, "i18n/en.json"), "utf8"));
const routes = ["", "ai-api", "testing", "feedback", "privacy", "account-deletion", "manual"];
const pending = new Set(["app/home-page.tsx", "app/site-document.tsx", ...routes.filter(Boolean).map((route) => `app/${route}/view.tsx`)]);
const shared = new Set(["app/language-switcher.tsx", "lib/site-seo.ts"]);
const missing = new Set();
const normalize = (text) => text.trim().replace(/\s+/g, " ");
const translate = (text) => {
  const key = normalize(text);
  if (!/[가-힣]/.test(key)) return text;
  if (!(key in dictionary)) { missing.add(key); return text; }
  return dictionary[key];
};
const publicLink = (text) => /^\/(?:$|(?:ai-api|testing|feedback|privacy|account-deletion|manual)(?:[\/#?]|$))/.test(text) ? `/en${text}` : text;
function resolveModule(from, specifier) {
  const base = path.resolve(path.dirname(from), specifier);
  return [base, `${base}.tsx`, `${base}.ts`].find((candidate) => fs.existsSync(candidate) && fs.statSync(candidate).isFile());
}
function relative(from, to, strip = false) {
  let result = path.relative(path.dirname(from), to).replaceAll("\\", "/");
  if (strip) result = result.replace(/\.tsx?$/, "");
  return result.startsWith(".") ? result : `./${result}`;
}

// 한국어 화면과 기능을 재사용하고 번역 누락은 빌드에서 차단합니다.
// 생성물은 수정하지 않으며, 문구 변경은 원본과 en.json에서 관리합니다.
for (const file of pending) {
  const sourceFile = path.join(root, file);
  const outputFile = path.join(target, file);
  const tree = ts.createSourceFile(file, fs.readFileSync(sourceFile, "utf8"), ts.ScriptTarget.Latest, true);
  const runtime = new Set();
  const result = ts.transform(tree, [(context) => {
    const f = context.factory;
    const call = (name, value) => { runtime.add(name); return f.createCallExpression(f.createIdentifier(name), undefined, [value]); };
    const visit = (node) => {
      if (file === "app/account-deletion/view.tsx" && ts.isJsxElement(node) && node.openingElement.tagName.getText(tree) === "li") {
        const source = node.getText(tree);
        const verb = source.includes("<strong>계정과 Google 시트") ? "Open " : source.includes("<strong>계정 및 초기 사용자 혜택 삭제") ? "Select " : "";
        if (verb) {
          const translated = ts.visitEachChild(node, visit, context);
          return f.updateJsxElement(translated, translated.openingElement, [f.createJsxText(verb), ...translated.children], translated.closingElement);
        }
      }
      if (ts.isImportDeclaration(node) && node.moduleSpecifier.text.startsWith(".")) {
        const imported = resolveModule(sourceFile, node.moduleSpecifier.text);
        if (imported) {
          const key = path.relative(root, imported).replaceAll("\\", "/");
          const generated = /\.tsx?$/.test(imported) && !shared.has(key);
          if (generated) pending.add(key);
          return f.updateImportDeclaration(node, node.modifiers, node.importClause, f.createStringLiteral(relative(outputFile, generated ? path.join(target, key) : imported, /\.tsx?$/.test(imported))), node.attributes);
        }
      }
      if (ts.isJsxText(node)) return f.createJsxText(/[가-힣]/.test(node.text) ? ` ${translate(node.text)} ` : node.text);
      if (ts.isStringLiteral(node) || ts.isNoSubstitutionTemplateLiteral(node)) {
        const isLink = (ts.isJsxAttribute(node.parent) && node.parent.name.getText(tree) === "href") ||
          (ts.isPropertyAssignment(node.parent) && node.parent.name.getText(tree) === "feedbackUrl");
        const translated = translate(node.text === "ko-KR" ? "en-US" : node.text);
        const value = isLink ? publicLink(translated) : translated;
        // JSX 속성의 따옴표와 특수문자는 문자열 식으로 안전하게 출력합니다.
        return ts.isJsxAttribute(node.parent) ? f.createJsxExpression(undefined, f.createStringLiteral(value)) : f.createStringLiteral(value);
      }
      if (ts.isTemplateExpression(node)) {
        const key = node.head.text + node.templateSpans.map((span, i) => `{${i}}${span.literal.text}`).join("");
        if (/[가-힣]/.test(key)) {
          const translated = translate(key);
          const parts = translated.split(/(\{\d+\})/);
          const expressions = [];
          let head = parts.shift() || "";
          while (parts.length) {
            const index = Number(parts.shift().slice(1, -1));
            expressions.push({ expression: ts.visitNode(node.templateSpans[index].expression, visit), text: parts.shift() || "" });
          }
          return expressions.length ? f.createTemplateExpression(f.createTemplateHead(head), expressions.map((span, i) => f.createTemplateSpan(span.expression, i === expressions.length - 1 ? f.createTemplateTail(span.text) : f.createTemplateMiddle(span.text)))) : f.createStringLiteral(head);
        }
        if (node.head.text.startsWith("/testing")) return f.updateTemplateExpression(node, f.createTemplateHead(`/en${node.head.text}`), node.templateSpans.map((span) => ts.visitNode(span, visit)));
      }
      if (ts.isPropertyAccessExpression(node) && node.name.text === "testerBenefitText") return call("englishText", ts.visitEachChild(node, visit, context));
      if (ts.isPropertyAccessExpression(node) && node.name.text === "feedbackUrl") return call("englishLink", node);
      if (ts.isPropertyAccessExpression(node) && node.name.text === "message" && /feedback-board|testing-enrollment/.test(file)) return call("englishError", node);
      return ts.visitEachChild(node, visit, context);
    };
    return (node) => ts.visitNode(node, visit);
  }]);
  let output = ts.createPrinter().printFile(result.transformed[0]);
  if (file === "app/home-interactions.tsx") output = output.replace('<div className={styles.heroCopy}>', '<div className={styles.heroCopy}><p className="media-language-note">App screens and videos are shown in Korean.</p>');
  if (runtime.size) {
    const statement = `import { ${[...runtime].join(", ")} } from ${JSON.stringify(relative(outputFile, path.join(root, "i18n/messages.ts"), true))};\n`;
    output = output.startsWith('"use client";') ? output.replace('"use client";', `"use client";\n${statement}`) : statement + output;
  }
  fs.mkdirSync(path.dirname(outputFile), { recursive: true });
  fs.writeFileSync(outputFile, `// Generated by scripts/generate-english.mjs.\n${output}`);
  result.dispose();
}
if (missing.size) throw new Error(`Missing English translations:\n${[...missing].join("\n")}`);
console.log(`[i18n] Generated ${pending.size} English modules; no missing translations.`);
