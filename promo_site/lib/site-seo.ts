import type { Metadata } from "next";

// 미리보기 배포 주소가 검색 대표 주소로 등록되지 않도록 공개 주소를 우선합니다.
export const siteUrl = new URL(
  process.env.NEXT_PUBLIC_SITE_URL?.trim() ||
    process.env.URL?.trim() ||
    "https://memorizeme-app.netlify.app",
).origin;

export function publicPageUrl(path: string) {
  const pathname = path === "/" || path.includes(".") ? path : `${path.replace(/\/$/, "")}/`;
  return new URL(pathname, `${siteUrl}/`).toString();
}


export const publicPaths = ["/", "/ai-api/", "/testing/", "/feedback/", "/manual/", "/privacy/", "/account-deletion/"];

export function localizedMetadata(path: string, locale: "ko" | "en", page: Metadata = {}): Metadata {
  const korean = new URL(path, `${siteUrl}/`).href;
  const english = new URL(`/en${path}`, `${siteUrl}/`).href;
  const title = page.title ?? (locale === "ko" ? "Memorize Me | 시트에서 시작하는 단어 학습" : "Memorize Me | Learn with your own wordbooks");
  const description = page.description ?? (locale === "ko" ? "Google 시트를 플래시카드, 퀴즈, 맞춤 복습과 AI 시험지로 이어주는 단어 학습 앱 Memorize Me." : "Turn your wordbooks into flashcards, quizzes and personalised review with Memorize Me.");
  return {
    ...page, title, description,
    alternates: { canonical: locale === "ko" ? korean : english, languages: { ko: korean, en: english, "x-default": korean } },
    openGraph: { title, description, url: locale === "ko" ? korean : english, type: "website", locale: locale === "ko" ? "ko_KR" : "en_US", alternateLocale: [locale === "ko" ? "en_US" : "ko_KR"], images: [{ url: `${siteUrl}/og-20261108.png`, width: 1792, height: 896, alt: "Memorize Me" }] },
    twitter: { card: "summary_large_image", title, description, images: [`${siteUrl}/og-20261108.png`] },
  };
}
